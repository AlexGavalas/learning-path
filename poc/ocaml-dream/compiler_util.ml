let read = Artifact_support.read
let write = Artifact_support.write
let mkdir = Artifact_support.mkdir
let fail message = failwith message
let sha256 text = Digestif.SHA256.(digest_string text |> to_hex)

let escape text =
  let buffer = Buffer.create (String.length text) in
  String.iter
    (function
      | '&' -> Buffer.add_string buffer "&amp;"
      | '<' -> Buffer.add_string buffer "&lt;"
      | '>' -> Buffer.add_string buffer "&gt;"
      | '"' -> Buffer.add_string buffer "&quot;"
      | character -> Buffer.add_char buffer character)
    text;
  Buffer.contents buffer

let unicode_chars text =
  let decoder = Uutf.decoder ~encoding:`UTF_8 (`String text) in
  let rec loop chars =
    match Uutf.decode decoder with
    | `Uchar char -> loop (char :: chars)
    | `End -> List.rev chars
    | `Malformed _ -> fail "Content must be valid UTF-8"
    | `Await -> assert false
  in
  loop []

let utf8 chars =
  let buffer = Buffer.create (List.length chars) in
  List.iter (Uutf.Buffer.add_utf_8 buffer) chars;
  Buffer.contents buffer

let unicode_space char = Uucp.White.is_white_space char || Uchar.to_int char = 0xfeff

let trim text =
  let rec drop = function char :: rest when unicode_space char -> drop rest | chars -> chars in
  unicode_chars text |> drop |> List.rev |> drop |> List.rev |> utf8

let lower text =
  unicode_chars text
  |> List.concat_map (fun char ->
      match Uucp.Case.Map.to_lower char with `Self -> [ char ] | `Uchars chars -> chars)
  |> utf8

let slug text =
  lower text |> unicode_chars
  |> List.filter_map (fun char ->
      match (Uchar.to_int char, Uucp.Gc.general_category char) with
      | 0x20, _ -> Some (Uchar.of_int 0x2d)
      | (0x2d | 0x5f), _ -> Some char
      | _, (`Ll | `Lu | `Lt | `Lm | `Lo | `Mn | `Mc | `Me | `Nd | `Nl | `No) -> Some char
      | _ -> None)
  |> utf8

let safe_slug value =
  Artifact_support.safe_path value
  && not
       (String.exists
          (fun char ->
            Char.code char <= 32 || Char.code char = 127 || List.mem char [ '?'; '#'; '\\' ])
          value)

let safe_url value =
  let normalized =
    String.to_seq value
    |> Seq.filter (fun char -> Char.code char > 32 && Char.code char <> 127)
    |> String.of_seq |> String.lowercase_ascii
  in
  match String.index_opt normalized ':' with
  | Some index ->
      let scheme = String.sub normalized 0 index in
      if
        Str.string_match (Str.regexp "^[a-z][a-z0-9+.-]*$") scheme 0
        && not (List.mem scheme [ "https"; "http"; "mailto"; "tel" ])
      then fail ("Unsupported URL scheme: " ^ value)
  | None -> ()

let rec files directory =
  Sys.readdir directory |> Array.to_list |> List.sort String.compare
  |> List.concat_map (fun name ->
      let path = Filename.concat directory name in
      match (Unix.lstat path).Unix.st_kind with
      | Unix.S_DIR -> files path
      | Unix.S_REG -> [ path ]
      | _ -> fail ("Only regular content files are supported: " ^ path))

let rec json level value =
  let indent count = String.make (count * 4) ' ' in
  match value with
  | `Assoc [] -> "{}"
  | `List [] -> "[]"
  | `Assoc fields ->
      "{\n"
      ^ (List.map
           (fun (key, value) ->
             indent (level + 1)
             ^ Yojson.Safe.to_string (`String key)
             ^ ": "
             ^ json (level + 1) value)
           fields
        |> String.concat ",\n")
      ^ "\n" ^ indent level ^ "}"
  | `List values ->
      let simple = not (List.exists (function `Assoc _ | `List _ -> true | _ -> false) values) in
      if simple then "[" ^ String.concat ", " (List.map (json level) values) ^ "]"
      else
        "[\n"
        ^ (List.map (fun value -> indent (level + 1) ^ json (level + 1) value) values
          |> String.concat ",\n")
        ^ "\n" ^ indent level ^ "]"
  | _ -> Yojson.Safe.to_string value

type styles = (string, string) Hashtbl.t

let style styles declaration =
  let name = "content-style-" ^ String.sub (sha256 declaration) 0 16 in
  Hashtbl.replace styles name declaration;
  name

let stylesheet styles =
  Hashtbl.to_seq styles |> List.of_seq
  |> List.sort (fun (left, _) (right, _) -> String.compare left right)
  |> List.map (fun (name, value) ->
      let declarations =
        String.split_on_char ';' value
        |> List.filter_map (fun declaration ->
            match String.index_opt declaration ':' with
            | None -> None
            | Some index ->
                let key = String.sub declaration 0 index |> String.trim in
                let value =
                  String.sub declaration (index + 1) (String.length declaration - index - 1)
                  |> String.trim
                in
                let value =
                  if String.starts_with ~prefix:"#" value then String.lowercase_ascii value
                  else value
                in
                Some ("    " ^ key ^ ": " ^ value ^ ";"))
      in
      ".note ." ^ name ^ " {\n" ^ String.concat "\n" declarations ^ "\n}\n")
  |> String.concat ""
