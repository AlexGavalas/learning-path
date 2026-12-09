let read path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let rec mkdir path =
  if not (Sys.file_exists path) then (
    mkdir (Filename.dirname path);
    Unix.mkdir path 0o755)

let write path body =
  mkdir (Filename.dirname path);
  let channel = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out channel) (fun () -> output_string channel body)

let safe_path path =
  path <> ""
  && List.for_all
       (fun part ->
         part <> "" && part <> "." && part <> ".."
         && not (String.exists (fun char -> char = '\\' || Char.code char < 32) part))
       (String.split_on_char '/' path)

let rec files root relative =
  let directory = Filename.concat root relative in
  Sys.readdir directory |> Array.to_list |> List.sort String.compare
  |> List.concat_map (fun name ->
      if String.starts_with ~prefix:"." name then []
      else
        let path = if relative = "" then name else relative ^ "/" ^ name in
        match (Unix.lstat (Filename.concat root path)).Unix.st_kind with
        | Unix.S_DIR -> files root path
        | Unix.S_REG -> [ path ]
        | _ -> failwith ("Only regular asset files are supported: " ^ path))

let sync_assets ~root ~output ~check =
  let open Yojson.Safe.Util in
  let source = root ^ "/public" in
  let paths = files source "" in
  let inventory = output ^ "/content/assets.json" in
  let previous =
    if Sys.file_exists inventory then
      Yojson.Safe.from_file inventory |> member "files" |> to_list
      |> List.map (fun entry -> entry |> member "path" |> to_string)
    else []
  in
  List.iter
    (fun path -> if not (safe_path path) then failwith "Unsafe asset inventory path")
    previous;
  let items =
    List.map
      (fun path ->
        let body = read (source ^ "/" ^ path) in
        let destination = output ^ "/public/" ^ path in
        if check then (
          if (not (Sys.file_exists destination)) || read destination <> body then
            failwith ("Missing/stale public asset: " ^ path))
        else if (not (Sys.file_exists destination)) || read destination <> body then
          write destination body;
        let digest = Digestif.SHA256.(digest_string body |> to_hex) in
        Printf.sprintf "        {\n            \"digest\": %s,\n            \"path\": %s\n        }"
          (Yojson.Safe.to_string (`String digest))
          (Yojson.Safe.to_string (`String path)))
      paths
  in
  List.iter
    (fun path ->
      if not (List.mem path paths) then (
        if check then failwith ("Obsolete asset: " ^ path);
        let target = output ^ "/public/" ^ path in
        if Sys.file_exists target then Unix.unlink target))
    previous;
  let expected = "{\n    \"files\": [\n" ^ String.concat ",\n" items ^ "\n    ]\n}\n" in
  if check then (
    if (not (Sys.file_exists inventory)) || read inventory <> expected then
      failwith "Stale asset inventory")
  else write inventory expected;
  Printf.printf "%s %d public assets\n%!"
    (if check then "Verified" else "Exported")
    (List.length paths)

let with_database ~readonly path callback =
  let database = if readonly then Sqlite3.db_open ~mode:`READONLY path else Sqlite3.db_open path in
  Fun.protect ~finally:(fun () -> ignore (Sqlite3.db_close database)) (fun () -> callback database)

let query database sql args =
  let statement = Sqlite3.prepare database sql in
  Fun.protect
    ~finally:(fun () -> Sqlite3.finalize statement |> Sqlite3.Rc.check)
    (fun () ->
      Sqlite3.bind_values statement (List.map (fun value -> Sqlite3.Data.TEXT value) args)
      |> Sqlite3.Rc.check;
      let rec loop result =
        match Sqlite3.step statement with
        | Sqlite3.Rc.ROW ->
            loop
              (List.init (Sqlite3.column_count statement) (Sqlite3.column_text statement) :: result)
        | Sqlite3.Rc.DONE -> List.rev result
        | code ->
            Sqlite3.Rc.check code;
            assert false
      in
      loop [])

let whitespace = function ' ' | '\t' | '\r' | '\n' | '\012' | '\011' -> true | _ -> false

let without_bullet line =
  let strip count text =
    let rec skip index =
      if index < String.length text && whitespace text.[index] then skip (index + 1) else index
    in
    let start = skip count in
    String.sub text start (String.length text - start)
  in
  let line = if String.starts_with ~prefix:"-" line then strip 1 line else line in
  if String.starts_with ~prefix:"+-" line then strip 2 line
  else if String.starts_with ~prefix:"+" line then strip 1 line
  else line

let heading line =
  let rec scan index =
    index < String.length line
    && if line.[index] = '#' then scan (index + 1) else index > 0 && whitespace line.[index]
  in
  scan 0

let search_rows catalog =
  let open Yojson.Safe.Util in
  if catalog |> member "version" |> to_int <> 1 then failwith "Unsupported catalog";
  catalog |> member "entries" |> to_list
  |> List.concat_map (fun entry ->
      if entry |> member "collection" |> to_string <> "notes" then []
      else
        let slug = entry |> member "slug" |> to_string in
        entry |> member "search_text" |> to_string |> String.split_on_char '\n'
        |> List.filter (fun line -> line <> "" && line <> "---" && not (heading line))
        |> List.map (fun line -> [ slug; without_bullet line ]))

let schema =
  "CREATE VIRTUAL TABLE notes_fts USING fts5(filename UNINDEXED, line, tokenize='trigram')"

let verify_index database digest rows =
  if
    query database "SELECT catalog_digest, CAST(version AS TEXT) FROM metadata" []
    <> [ [ digest; "1" ] ]
    || query database "SELECT sql FROM sqlite_master WHERE name='notes_fts'" [] <> [ [ schema ] ]
    || query database "SELECT filename, line FROM notes_fts ORDER BY rowid" [] <> rows
    || query database "PRAGMA integrity_check" [] <> [ [ "ok" ] ]
  then failwith "Stale or invalid bundled SQLite index; rebuild Dream artifacts"

let search_index ~output ~check =
  let catalog_path = output ^ "/content/catalog.json" in
  let catalog = read catalog_path in
  let rows = search_rows (Yojson.Safe.from_string catalog) in
  let digest = Digest.string catalog |> Digest.to_hex in
  let path = output ^ "/content/search.sqlite" in
  (if check then
     with_database ~readonly:true path (fun database -> verify_index database digest rows)
   else
     let temporary = path ^ ".tmp." ^ string_of_int (Unix.getpid ()) in
     Fun.protect
       ~finally:(fun () -> if Sys.file_exists temporary then Unix.unlink temporary)
       (fun () ->
         with_database ~readonly:false temporary (fun database ->
             Sqlite3.exec database
               ("BEGIN; " ^ schema
              ^ "; CREATE TABLE metadata (catalog_digest TEXT NOT NULL, version INTEGER NOT NULL);"
               )
             |> Sqlite3.Rc.check;
             List.iter
               (fun values -> ignore (query database "INSERT INTO notes_fts VALUES (?, ?)" values))
               rows;
             ignore (query database "INSERT INTO metadata VALUES (?, 1)" [ digest ]);
             Sqlite3.exec database
               "COMMIT; INSERT INTO notes_fts(notes_fts) VALUES ('integrity-check')"
             |> Sqlite3.Rc.check;
             verify_index database digest rows);
         Unix.rename temporary path));
  Printf.printf "%s bundled SQLite search index (%d lines)\n%!"
    (if check then "Verified" else "Built")
    (List.length rows)

let seed_preview ~root ~output =
  let source = root ^ "/poc/ocaml-dream/public" in
  files source ""
  |> List.iter (fun path ->
      if path <> "content.css" then write (output ^ "/public/" ^ path) (read (source ^ "/" ^ path)))

(* A new dev generation must not resurrect a root asset deleted since the last
   production build. Seed only app-owned resources; sync current root assets. *)
let seed_development ~root ~output =
  let open Yojson.Safe.Util in
  let source = root ^ "/poc/ocaml-dream/public" in
  let inventory = root ^ "/poc/ocaml-dream/content/assets.json" in
  let exported =
    if Sys.file_exists inventory then
      Yojson.Safe.from_file inventory |> member "files" |> to_list
      |> List.map (fun entry -> entry |> member "path" |> to_string)
    else []
  in
  files source ""
  |> List.iter (fun path ->
      if
        path <> "content.css"
        && (not (List.mem path exported))
        && not (Sys.file_exists (root ^ "/public/" ^ path))
      then write (output ^ "/public/" ^ path) (read (source ^ "/" ^ path)))
