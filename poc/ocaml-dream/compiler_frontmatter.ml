type metadata = {
  title : string;
  created : string;
  updated : string;
  published : bool;
  features : string list;
  slug : string option;
}

let valid_date value =
  try
    if String.length value <> 10 || value.[4] <> '-' || value.[7] <> '-' then false
    else
      let digits start count =
        let text = String.sub value start count in
        if not (String.for_all (fun char -> char >= '0' && char <= '9') text) then raise Exit;
        int_of_string text
      in
      let year = digits 0 4 and month = digits 5 2 and day = digits 8 2 in
      let leap = year mod 400 = 0 || (year mod 4 = 0 && year mod 100 <> 0) in
      let days = [| 31; (if leap then 29 else 28); 31; 30; 31; 30; 31; 31; 30; 31; 30; 31 |] in
      month >= 1 && month <= 12 && day >= 1 && day <= days.(month - 1)
  with _ -> false

let parse source =
  let line start =
    let finish =
      Option.value ~default:(String.length source) (String.index_from_opt source start '\n')
    in
    let text = String.sub source start (finish - start) in
    let text =
      if String.ends_with ~suffix:"\r" text then String.sub text 0 (String.length text - 1)
      else text
    in
    (text, min (String.length source) (finish + 1))
  in
  let first, start = line 0 in
  if first <> "---" then failwith "Missing YAML frontmatter";
  let rec closing position =
    if position >= String.length source then failwith "Unterminated YAML frontmatter";
    let text, next = line position in
    if text = "---" then (position, next) else closing next
  in
  let finish, body_start = closing start in
  let header = String.sub source start (finish - start) in
  let fields =
    match Yaml.of_string header with
    | Ok (`O fields) -> fields
    | Ok _ -> failwith "Frontmatter must be a YAML object"
    | Error (`Msg error) -> failwith ("Invalid frontmatter: " ^ error)
  in
  let seen = Hashtbl.create 8 in
  List.iter
    (fun (key, _) ->
      if Hashtbl.mem seen key then failwith ("Duplicate frontmatter key: " ^ key);
      if not (List.mem key [ "title"; "created"; "updated"; "published"; "slug"; "features" ]) then
        failwith ("Unknown frontmatter key: " ^ key);
      Hashtbl.add seen key ())
    fields;
  let string key =
    match List.assoc_opt key fields with
    | Some (`String value) -> value
    | _ -> failwith ("Expected frontmatter string: " ^ key)
  in
  let title = Compiler_util.trim (string "title") in
  if title = "" then failwith "Frontmatter title cannot be empty";
  let date key =
    let value = string key in
    if not (valid_date value) then failwith ("Expected real YYYY-MM-DD date: " ^ key);
    value
  in
  let published =
    match List.assoc_opt "published" fields with
    | None -> false
    | Some (`Bool value) -> value
    | _ -> failwith "published must be a boolean"
  in
  let features =
    match List.assoc_opt "features" fields with
    | None -> []
    | Some (`A values) ->
        List.map
          (function `String "banner" -> "banner" | _ -> failwith "Unsupported article feature")
          values
    | _ -> failwith "features must be an array"
  in
  let slug =
    match List.assoc_opt "slug" fields with
    | None -> None
    | Some (`String value) when value <> "" -> Some value
    | _ -> failwith "slug must be a nonempty string"
  in
  ( { title; created = date "created"; updated = date "updated"; published; features; slug },
    String.sub source body_start (String.length source - body_start) )
