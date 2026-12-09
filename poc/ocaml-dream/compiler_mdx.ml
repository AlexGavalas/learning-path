(* A deliberately restricted MDX lexer. Cmarkit's source locations protect real
   Markdown code blocks, code spans and autolinks before any MDX token is read. *)
let native_elements =
  String.split_on_char ' '
    "a abbr b blockquote br button caption cite code col colgroup dd del details div dl dt em \
     figcaption figure h1 h2 h3 h4 h5 h6 hr i img kbd li mark ol p pre s samp section small span \
     strong sub summary sup table tbody td th thead tr u ul var"

let void_elements = [ "br"; "hr"; "img"; "col" ]

let sandbox =
  "allow-forms allow-modals allow-popups allow-presentation allow-same-origin allow-scripts"

let imports =
  [
    ("CopyToClipboard", "../../components/copy-to-clipboard/copy-to-clipboard.astro");
    ("NanostoresDemo", "~components/demo/nanostores/nanostores.astro");
    ("CustomizableSelectDemo", "~components/demo/customizable-select/customizable-select.astro");
    ("CssFunctionDemo", "~components/demo/css-function/css-function.astro");
  ]

let demos =
  [
    ( "NanostoresDemo",
      ( "Nanostores",
        "https://stackblitz.com/edit/vitejs-vite-yglqkskh?view=preview",
        "https://stackblitz.com/edit/vitejs-vite-yglqkskh?ctl=1&embed=1&hideExplorer=1&hideNavigation=1&view=preview&corp=1"
      ) );
    ( "CustomizableSelectDemo",
      ( "customisable select",
        "https://stackblitz.com/edit/stackblitz-starters-bxosqtjk?view=preview",
        "https://stackblitz.com/edit/stackblitz-starters-bxosqtjk?ctl=1&embed=1&hideNavigation=1&view=preview&corp=1"
      ) );
    ( "CssFunctionDemo",
      ( "CSS function",
        "https://stackblitz.com/edit/stackblitz-starters-egrcmmbu?view=both&file=styles.css",
        "https://stackblitz.com/edit/stackblitz-starters-egrcmmbu?ctl=1&embed=1&hideExplorer=1&hideNavigation=1&view=both&file=styles.css&corp=1"
      ) );
  ]

let embed_sources = List.map (fun (_, (_, _, source)) -> source) demos

let demo_html (name, url, embed) =
  let escape = Compiler_util.escape in
  "\n\n<p>The interactive " ^ escape name
  ^ " demo requires JavaScript. The complete explanation and source examples below work without \
     it. " ^ "<a href=\"" ^ escape url
  ^ "\" rel=\"nofollow\" target=\"_blank\">Open the optional interactive demo on StackBlitz</a></p>\n"
  ^ "<iframe allow=\"cross-origin-isolated\" class=\"stackblitz-embed\" loading=\"lazy\" sandbox=\""
  ^ sandbox ^ "\" src=\"" ^ escape embed ^ "\" title=\"" ^ escape name ^ " demo\"></iframe>\n\n"

type scanner = { text : string; mutable position : int }

let character scanner =
  if scanner.position < String.length scanner.text then Some scanner.text.[scanner.position]
  else None

let advance scanner = scanner.position <- scanner.position + 1

let spaces scanner =
  while match character scanner with Some (' ' | '\n' | '\t' | '\r') -> true | _ -> false do
    advance scanner
  done

let is_identifier = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | ':' -> true
  | _ -> false

let identifier scanner =
  let start = scanner.position in
  while match character scanner with Some char -> is_identifier char | None -> false do
    advance scanner
  done;
  if scanner.position = start then failwith "Expected an MDX identifier";
  String.sub scanner.text start (scanner.position - start)

let quoted scanner =
  match character scanner with
  | Some (('\'' | '"') as quote) ->
      advance scanner;
      let start = scanner.position in
      while match character scanner with Some char -> char <> quote | None -> false do
        advance scanner
      done;
      if character scanner = None then failwith "Unterminated MDX string attribute";
      let value = String.sub scanner.text start (scanner.position - start) in
      advance scanner;
      value
  | _ -> failwith "MDX attribute expressions are unsupported; use a quoted literal"

let import scanner =
  scanner.position <- scanner.position + 6;
  spaces scanner;
  let binding = identifier scanner in
  spaces scanner;
  if identifier scanner <> "from" then
    failwith "Only approved default component imports are supported";
  spaces scanner;
  let source = quoted scanner in
  if List.assoc_opt binding imports <> Some source then
    failwith ("Unsupported component import: " ^ binding);
  while match character scanner with Some (' ' | '\t' | '\r') -> true | _ -> false do
    advance scanner
  done;
  if character scanner = Some ';' then advance scanner;
  while match character scanner with Some (' ' | '\t' | '\r') -> true | _ -> false do
    advance scanner
  done;
  if not (List.mem (character scanner) [ None; Some '\n' ]) then
    failwith "Unsupported MDX module statement"

let tag scanner =
  advance scanner;
  let closing = character scanner = Some '/' in
  if closing then advance scanner;
  let name = if character scanner = Some '>' then "" else identifier scanner in
  let rec attributes result =
    spaces scanner;
    match character scanner with
    | Some '>' ->
        advance scanner;
        (name, closing, false, List.rev result)
    | Some '/' ->
        advance scanner;
        if character scanner <> Some '>' then failwith "Malformed MDX closing tag";
        advance scanner;
        (name, closing, true, List.rev result)
    | None -> failwith "Unterminated MDX tag"
    | _ ->
        if closing then failwith "Closing tags cannot have attributes";
        let key = identifier scanner in
        spaces scanner;
        let value =
          if character scanner = Some '=' then (
            advance scanner;
            spaces scanner;
            Some
              ( quoted scanner |> fun value ->
                Soup.parse
                  ("<span>" ^ String.concat "&lt;" (String.split_on_char '<' value) ^ "</span>")
                |> Soup.texts |> String.concat "" ))
          else None
        in
        if List.mem_assoc key result then failwith ("Duplicate MDX attribute: " ^ key);
        attributes ((key, value) :: result)
  in
  attributes []

let validate_attributes attributes =
  List.iter
    (fun (key, value) ->
      let lower = String.lowercase_ascii key in
      if String.starts_with ~prefix:"on" lower || lower = "srcdoc" then
        failwith ("Browser script attribute is not allowed: " ^ key);
      if List.mem lower [ "href"; "src"; "action"; "formaction"; "xlink:href" ] then
        Option.iter Compiler_util.safe_url value)
    attributes

let protected_ranges document =
  let span metadata =
    let location = Cmarkit.Meta.textloc metadata in
    (Cmarkit.Textloc.first_byte location, Cmarkit.Textloc.last_byte location + 1)
  in
  let block _ ranges = function
    | Cmarkit.Block.Code_block (_, metadata) -> Cmarkit.Folder.ret (span metadata :: ranges)
    | _ -> Cmarkit.Folder.default
  in
  let inline _ ranges = function
    | Cmarkit.Inline.Code_span (_, metadata) | Cmarkit.Inline.Autolink (_, metadata) ->
        Cmarkit.Folder.ret (span metadata :: ranges)
    | _ -> Cmarkit.Folder.default
  in
  Cmarkit.Folder.fold_doc (Cmarkit.Folder.make ~block ~inline ()) [] document |> List.sort compare

let rewrite text =
  let document = Cmarkit.Doc.of_string ~locs:true ~layout:true text in
  let protected = ref (protected_ranges document) in
  let scanner = { text; position = 0 } in
  let output = Buffer.create (String.length text) and stack = ref [] in
  let length = String.length text in
  let at_word word =
    let size = String.length word in
    scanner.position + size <= length
    && String.sub text scanner.position size = word
    && (scanner.position + size = length || not (is_identifier text.[scanner.position + size]))
  in
  let line_start () =
    let rec check index =
      index < 0
      || text.[index] = '\n'
      || (List.mem text.[index] [ ' '; '\t'; '\r' ] && check (index - 1))
    in
    check (scanner.position - 1)
  in
  while scanner.position < length do
    protected := List.filter (fun (_, finish) -> finish > scanner.position) !protected;
    match !protected with
    | (start, finish) :: _ when start <= scanner.position ->
        Buffer.add_substring output text scanner.position (finish - scanner.position);
        scanner.position <- finish
    | _ ->
        if text.[scanner.position] = '\\' && scanner.position + 1 < length then (
          Buffer.add_substring output text scanner.position 2;
          scanner.position <- scanner.position + 2)
        else if line_start () && at_word "import" then import scanner
        else if line_start () && at_word "export" then
          failwith "Executable MDX exports are unsupported"
        else if
          text.[scanner.position] = '<'
          && scanner.position + 1 < length
          && List.mem text.[scanner.position + 1] [ '!'; '?' ]
        then failwith "MDX comments and declarations are unsupported"
        else if text.[scanner.position] = '{' then
          failwith "Executable MDX expressions are unsupported"
        else if
          text.[scanner.position] = '<'
          && scanner.position + 1 < length
          && (is_identifier text.[scanner.position + 1]
             || List.mem text.[scanner.position + 1] [ '/'; '>' ])
        then (
          let name, closing, self_closing, attributes = tag scanner in
          validate_attributes attributes;
          if List.mem_assoc name demos then (
            if closing || (not self_closing) || attributes <> [] then
              failwith "Demo components must be empty and have no attributes";
            Buffer.add_string output (demo_html (List.assoc name demos)))
          else
            let custom = name = "CopyToClipboard" || name = "" in
            if (not custom) && not (List.mem name native_elements) then
              failwith ("Unsupported MDX component/element: " ^ name);
            if name = "CopyToClipboard" && List.exists (fun (key, _) -> key <> "prefix") attributes
            then failwith "Unsupported clipboard attributes";
            if closing then
              match !stack with
              | head :: rest when head = name -> stack := rest
              | _ -> failwith ("Unbalanced MDX closing tag: " ^ name)
            else if (not self_closing) && not (List.mem name void_elements) then
              stack := name :: !stack;
            if not custom then (
              Buffer.add_string output ("<" ^ (if closing then "/" else "") ^ name);
              List.iter
                (fun (key, value) ->
                  let key = if key = "className" then "class" else key in
                  Buffer.add_string output (" " ^ key);
                  Option.iter
                    (fun value ->
                      Buffer.add_string output ("=\"" ^ Compiler_util.escape value ^ "\""))
                    value)
                attributes;
              Buffer.add_char output '>';
              if self_closing && not (List.mem name void_elements) then
                Buffer.add_string output ("</" ^ name ^ ">")))
        else (
          Buffer.add_char output text.[scanner.position];
          advance scanner)
  done;
  if !stack <> [] then failwith ("Unclosed MDX element: " ^ List.hd !stack);
  Buffer.contents output
