type options = { root : string; source : string; output : string; drafts : bool; check : bool }

let rec resolved path =
  if Sys.file_exists path then Unix.realpath path
  else
    let parent = Filename.dirname path in
    if parent = path then path else Filename.concat (resolved parent) (Filename.basename path)

let validate_output options =
  let production = resolved (options.root ^ "/poc/ocaml-dream") in
  let output = resolved options.output in
  if
    options.drafts
    && (Sys.getenv_opt "VERCEL" <> None
       || Sys.getenv_opt "VERCEL_ENV" <> None
       || Sys.getenv_opt "DREAM_ENV" = Some "production")
  then failwith "Draft compilation is local-only";
  let local_output =
    List.exists
      (fun name ->
        output = production ^ "/" ^ name
        || String.starts_with ~prefix:(production ^ "/" ^ name ^ "/") output)
      [ ".preview"; ".dev" ]
  in
  if
    options.drafts
    && (output = production
       || (String.starts_with ~prefix:(production ^ "/") output && not local_output))
  then failwith "Draft compilation cannot overwrite production artifacts; use .preview or .dev"

let compile options =
  validate_output options;
  let styles = Hashtbl.create 32 and seen = Hashtbl.create 64 in
  let entries = ref [] and excluded = ref [] and outputs = ref [] in
  let output path body = outputs := (path, body) :: !outputs in
  List.iter
    (fun collection ->
      let directory = options.source ^ "/" ^ collection in
      if not (Sys.file_exists directory && Sys.is_directory directory) then
        failwith ("Missing source collection: " ^ collection);
      Compiler_util.files directory
      |> List.filter (fun path -> Filename.check_suffix path ".mdx")
      |> List.iter (fun path ->
          try
            let source = Compiler_util.read path in
            ignore (Compiler_util.unicode_chars source);
            let metadata, body = Compiler_frontmatter.parse source in
            let relative =
              String.sub path
                (String.length directory + 1)
                (String.length path - String.length directory - 1)
            in
            let slug =
              match metadata.slug with
              | Some slug -> slug
              | None ->
                  let slug =
                    Filename.remove_extension relative
                    |> String.split_on_char '/' |> List.map Compiler_util.slug |> String.concat "/"
                  in
                  if String.ends_with ~suffix:"/index" slug then
                    String.sub slug 0 (String.length slug - 6)
                  else slug
            in
            if not (Compiler_util.safe_slug slug) then failwith ("Unsafe content slug: " ^ slug);
            let key = collection ^ "/" ^ slug in
            if Hashtbl.mem seen key then failwith ("Duplicate content route: " ^ key);
            Hashtbl.add seen key ();
            let identity =
              [
                ("source_file", `String ("src/content/" ^ collection ^ "/" ^ relative));
                ("collection", `String collection);
                ("slug", `String slug);
              ]
            in
            if (not metadata.published) && not options.drafts then
              excluded := `Assoc identity :: !excluded
            else
              let html = Compiler_markdown.render styles body in
              let file = "rendered/" ^ collection ^ "/" ^ slug ^ ".html" in
              output ("content/" ^ file)
                (html ^ if String.ends_with ~suffix:"\n" html then "" else "\n");
              entries :=
                `Assoc
                  (identity
                  @ (if metadata.published then [] else [ ("draft", `Bool true) ])
                  @ [
                      ("body_file", `String file);
                      ("search_text", `String body);
                      ("source_digest", `String (Compiler_util.sha256 source));
                      ("created", `String metadata.created);
                      ( "features",
                        `List (List.map (fun feature -> `String feature) metadata.features) );
                      ("title", `String metadata.title);
                      ("updated", `String metadata.updated);
                    ])
                :: !entries
          with error ->
            let backtrace = Printexc.get_raw_backtrace () in
            let message =
              match error with Failure message -> message | _ -> Printexc.to_string error
            in
            Printexc.raise_with_backtrace (Failure (path ^ ": " ^ message)) backtrace))
    [ "notes"; "summaries"; "blog" ];
  let entries = List.rev !entries and excluded = List.rev !excluded in
  output "content/catalog.json"
    (Compiler_util.json 0
       (`Assoc
          ([ ("entries", `List entries); ("excluded", `List excluded) ]
          @ (if options.drafts then [ ("preview", `Bool true) ] else [])
          @ [ ("version", `Int 1) ]))
    ^ "\n");
  output "public/content.css" (Compiler_util.stylesheet styles);
  (* Render and validate the entire corpus before touching existing output. *)
  let existing = options.output ^ "/content/rendered" in
  let stale =
    if Sys.file_exists existing then
      Compiler_util.files existing
      |> List.filter (fun path ->
          let relative =
            String.sub path
              (String.length options.output + 1)
              (String.length path - String.length options.output - 1)
          in
          not (List.mem_assoc relative !outputs))
    else []
  in
  let changed =
    !outputs
    |> List.filter (fun (path, body) ->
        let target = options.output ^ "/" ^ path in
        (not (Sys.file_exists target)) || Compiler_util.read target <> body)
  in
  if options.check then (
    if changed <> [] || stale <> [] then
      failwith
        (Printf.sprintf "Native content is stale: %d changed/missing, %d obsolete files"
           (List.length changed) (List.length stale)))
  else (
    List.iter (fun (path, body) -> Compiler_util.write (options.output ^ "/" ^ path) body) changed;
    List.iter Unix.unlink stale);
  Printf.printf "%s %d %s entries; excluded %d drafts (native OCaml)\n%!"
    (if options.check then "Checked" else "Compiled")
    (List.length entries)
    (if options.drafts then "preview" else "published")
    (List.length excluded)
