(* All SQL is parameterized. The index is generated at build time, never updated
   by the server, and lives outside the public asset directory. *)
let with_statement database sql callback =
  let statement = Sqlite3.prepare database sql in
  Fun.protect
    ~finally:(fun () -> Sqlite3.finalize statement |> Sqlite3.Rc.check)
    (fun () -> callback statement)

let rows database sql parameters =
  with_statement database sql (fun statement ->
      Sqlite3.bind_values statement (List.map (fun value -> Sqlite3.Data.TEXT value) parameters)
      |> Sqlite3.Rc.check;
      let rec read result =
        match Sqlite3.step statement with
        | Sqlite3.Rc.ROW ->
            read ((Sqlite3.column_text statement 0, Sqlite3.column_text statement 1) :: result)
        | Sqlite3.Rc.DONE -> List.rev result
        | code ->
            Sqlite3.Rc.check code;
            assert false
      in
      read [])

let open_index ~catalog_path ~path =
  let database = Sqlite3.db_open ~mode:`READONLY path in
  try
    Sqlite3.exec database "PRAGMA query_only = ON" |> Sqlite3.Rc.check;
    let expected = Digest.file catalog_path |> Digest.to_hex in
    let metadata = rows database "SELECT catalog_digest, CAST(version AS TEXT) FROM metadata" [] in
    if metadata <> [ (expected, "1") ] then
      failwith "Bundled search index does not match content; run pnpm build:dream:content";
    (* Prepare the FTS query at startup so missing FTS5/trigram support fails loudly. *)
    with_statement database "SELECT filename, line FROM notes_fts WHERE line MATCH ?" (fun _ -> ());
    database
  with error ->
    ignore (Sqlite3.db_close database);
    raise error

let unicode_length text =
  String.fold_left
    (fun count character -> if Char.code character land 0xc0 = 0x80 then count else count + 1)
    0 text

let escape_like text =
  let buffer = Buffer.create (String.length text) in
  String.iter
    (fun character ->
      if List.mem character [ '\\'; '%'; '_' ] then Buffer.add_char buffer '\\';
      Buffer.add_char buffer character)
    text;
  Buffer.contents buffer

let escape_phrase text = String.split_on_char '"' text |> String.concat "\"\""

let query database text =
  let text = String.trim text in
  if text = "" then []
  else
    let sql, pattern =
      if unicode_length text < 3 then
        ( "SELECT filename, line FROM notes_fts WHERE line LIKE ? ESCAPE '\\' ORDER BY rowid",
          "%" ^ escape_like text ^ "%" )
      else
        ( "SELECT filename, line FROM notes_fts WHERE line MATCH ? ORDER BY rowid",
          "\"" ^ escape_phrase text ^ "\"" )
    in
    rows database sql [ pattern ]
