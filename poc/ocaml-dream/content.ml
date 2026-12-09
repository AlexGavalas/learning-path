type collection = Notes | Summaries | Blog

type note = {
  collection : collection;
  slug : string;
  title : string;
  created : string;
  updated : string;
  markdown : string;
  html : string;
  features : string list;
  draft : bool;
}

let read_file path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let collection_of_string = function
  | "notes" -> Notes
  | "summaries" -> Summaries
  | "blog" -> Blog
  | value -> failwith ("Unknown collection: " ^ value)

let collection_name = function Notes -> "notes" | Summaries -> "summaries" | Blog -> "blog"
let collection_url = function Notes -> "/" | Summaries -> "/summaries" | Blog -> "/blog"

let note_path note =
  let prefix =
    match note.collection with Notes -> "notes" | Summaries -> "summary" | Blog -> "blog"
  in
  Dream.to_path (prefix :: String.split_on_char '/' note.slug)

let safe_segments path =
  path <> ""
  && List.for_all
       (fun part ->
         part <> "" && part <> "." && part <> ".."
         && not (String.exists (fun character -> character = '\\' || Char.code character < 32) part))
       (String.split_on_char '/' path)

let load () =
  let open Yojson.Safe.Util in
  let catalog = Yojson.Safe.from_file (Settings.directory ^ "/content/catalog.json") in
  if catalog |> member "version" |> to_int <> 1 then failwith "Unsupported content catalog version";
  let preview_catalog = catalog |> member "preview" = `Bool true in
  if preview_catalog <> Settings.preview then
    failwith "Content catalog mode does not match server mode";
  let notes =
    catalog |> member "entries" |> to_list
    |> List.map (fun entry ->
        let field name = entry |> member name |> to_string in
        let collection = collection_of_string (field "collection") in
        let slug = field "slug" in
        if not (safe_segments slug) then failwith "Invalid content slug";
        let body_file = field "body_file" in
        if body_file <> "rendered/" ^ collection_name collection ^ "/" ^ slug ^ ".html" then
          failwith "Content body path does not match its public route";
        let draft = entry |> member "draft" = `Bool true in
        if draft && not Settings.preview then failwith "Draft content in production catalog";
        {
          collection;
          slug;
          draft;
          title = field "title";
          created = field "created";
          updated = field "updated";
          markdown = field "search_text";
          html = read_file (Settings.directory ^ "/content/" ^ body_file);
          features = entry |> member "features" |> to_list |> List.map to_string;
        })
  in
  let paths = List.map note_path notes in
  if List.length paths <> List.length (List.sort_uniq String.compare paths) then
    failwith "Duplicate public content routes";
  notes

let collection_notes notes collection =
  List.filter (fun note -> note.collection = collection) notes
  |> List.stable_sort (fun left right ->
      let date note = if collection = Notes then note.updated else note.created in
      String.compare (date right) (date left))

let date_parts date = Scanf.sscanf date "%d-%d-%d" (fun year month day -> (year, month, day))

let short_date date =
  let year, month, day = date_parts date in
  Printf.sprintf "%02d/%02d/%02d" day month (year mod 100)

let long_date date =
  let year, month, day = date_parts date in
  let months =
    [| "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct"; "Nov"; "Dec" |]
  in
  Printf.sprintf "%d %s %d" day months.(month - 1) year
