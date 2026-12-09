let directory () = Sys.getenv_opt "DREAM_COMPILER_DATA" |> Option.value ~default:"compiler-data"

let highlighter =
  lazy
    (let open Yojson.Safe.Util in
     let directory = directory () in
     let manifest = Yojson.Safe.from_file (directory ^ "/provenance.json") in
     manifest |> member "files" |> to_assoc
     |> List.iter (fun (name, digest) ->
         if
           (not (Artifact_support.safe_path name))
           || Compiler_util.sha256 (Compiler_util.read (directory ^ "/" ^ name)) <> to_string digest
         then failwith ("Compiler grammar/theme data checksum mismatch: " ^ name));
     let grammars =
       Sys.readdir directory |> Array.to_list |> List.sort String.compare
       |> List.filter (fun name ->
           Filename.check_suffix name ".json"
           && not (List.mem name [ "provenance.json"; "monokai.json" ]))
       |> List.map (fun name ->
           (Filename.remove_extension name, Compiler_util.read (directory ^ "/" ^ name)))
     in
     (Ochre.load_exn grammars, Ochre.Theme.load_from_file_exn (directory ^ "/monokai.json")))

let language = function
  | "js" -> "javascript"
  | "ts" -> "typescript"
  | "bash" | "sh" | "zsh" -> "shellscript"
  | "" -> "plaintext"
  | value -> value

(* VS Code's binary tokens coalesce identical styles before Shiki carries
   standalone whitespace into the following token. Matching these boundaries
   also preserves browser glyph shaping and the existing pixel baselines. *)
let merge_styles tokens =
  List.fold_left
    (fun result (token : Ochre.Token.styled_token) ->
      match result with
      | (previous : Ochre.Token.styled_token) :: rest
        when previous.foreground = token.foreground
             && previous.background = token.background
             && previous.font_style = token.font_style ->
          { previous with text = previous.text ^ token.text } :: rest
      | _ -> token :: result)
    [] tokens
  |> List.rev

let merge_whitespace tokens =
  let decorated (token : Ochre.Token.styled_token) =
    List.exists
      (fun style -> List.mem style token.font_style)
      [ Ochre.Token.Underline; Ochre.Token.Strikethrough ]
  in
  let rec loop carry result = function
    | [] -> List.rev result
    | (token : Ochre.Token.styled_token) :: rest ->
        if
          rest <> []
          && (not (decorated token))
          && String.for_all (fun char -> List.mem char [ ' '; '\t'; '\r'; '\n' ]) token.text
        then loop (carry ^ token.text) result rest
        else if carry <> "" && decorated token then
          let whitespace =
            { token with text = carry; foreground = None; background = None; font_style = [] }
          in
          loop "" (token :: whitespace :: result) rest
        else loop "" ({ token with text = carry ^ token.text } :: result) rest
  in
  loop "" [] tokens

let render styles ~language:label code =
  let highlighter, theme = Lazy.force highlighter in
  let tokens = Ochre.to_tokens highlighter ~theme ~lang:(language label) (code ^ "\n") in
  (* TextMate requires a terminating newline on every tokenized line. Strip
     that protocol newline before generating the HTML line separators. *)
  let tokens =
    List.map
      (fun line ->
        match List.rev line with
        | [] -> []
        | (last : Ochre.Token.styled_token) :: rest ->
            let text =
              if String.ends_with ~suffix:"\n" last.text then
                String.sub last.text 0 (String.length last.text - 1)
              else last.text
            in
            List.rev ({ last with text } :: rest)
            |> List.filter (fun (token : Ochre.Token.styled_token) -> token.text <> ""))
      tokens
  in
  let font styles =
    (if List.mem Ochre.Token.Italic styles then ";font-style:italic" else "")
    ^ (if List.mem Ochre.Token.Bold styles then ";font-weight:bold" else "")
    ^ (if List.mem Ochre.Token.Underline styles then ";text-decoration:underline" else "")
    ^ if List.mem Ochre.Token.Strikethrough styles then ";text-decoration:line-through" else ""
  in
  let lines =
    tokens
    |> List.map (fun line -> merge_whitespace (merge_styles line))
    |> List.map (fun line ->
        "<span class=\"line\">"
        ^ (line
          |> List.map (fun (token : Ochre.Token.styled_token) ->
              let foreground =
                Option.value ~default:theme.fg token.foreground |> String.uppercase_ascii
              in
              let declaration = "color:" ^ foreground ^ font token.font_style in
              let class_name = Compiler_util.style styles declaration in
              "<span class=\"" ^ class_name ^ "\">" ^ Compiler_util.escape token.text ^ "</span>")
          |> String.concat "")
        ^ "</span>")
  in
  let pre = Compiler_util.style styles "background-color:#272822;color:#F8F8F2;overflow-x:auto" in
  "<pre class=\"" ^ pre ^ "\" tabindex=\"0\""
  ^ (if label = "" then "" else " data-language=\"" ^ Compiler_util.escape label ^ "\"")
  ^ "><code>" ^ String.concat "\n" lines ^ "</code></pre>"
