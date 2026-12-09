let validate_style value =
  let lower = String.lowercase_ascii value in
  List.iter
    (fun forbidden ->
      try
        ignore (Str.search_forward (Str.regexp_string forbidden) lower 0);
        failwith ("Unsupported content CSS: " ^ forbidden)
      with Not_found -> ())
    [ "expression"; "javascript"; "url("; "@"; "\\"; "{"; "}" ]

let normalize styles html =
  let document = Soup.parse ("<body>" ^ html ^ "</body>") in
  let body =
    match Soup.select_one "body" document with
    | Some body -> body
    | None -> failwith "Invalid rendered HTML"
  in
  Soup.select "*" body |> Soup.to_list
  |> List.iter (fun element ->
      let tag = Soup.name element in
      if not (List.mem tag ("iframe" :: Compiler_mdx.native_elements)) then
        failwith ("Unsupported rendered HTML: " ^ tag);
      Soup.fold_attributes
        (fun () key value ->
          let key = String.lowercase_ascii key in
          if String.starts_with ~prefix:"on" key || key = "srcdoc" then
            failwith ("Browser script attribute: " ^ key);
          if List.mem key [ "src"; "href"; "action"; "formaction"; "xlink:href" ] then
            Compiler_util.safe_url value)
        () element;
      if tag = "iframe" then
        if
          (not
             (List.mem
                (Option.value ~default:"" (Soup.attribute "src" element))
                Compiler_mdx.embed_sources))
          || Soup.attribute "sandbox" element <> Some Compiler_mdx.sandbox
        then failwith "Only approved StackBlitz frames are supported";
      Option.iter
        (fun declaration ->
          validate_style declaration;
          let class_name = Compiler_util.style styles declaration in
          Soup.set_attribute "class"
            (String.concat " " (Soup.classes element @ [ class_name ]))
            element;
          Soup.delete_attribute "style" element)
        (Soup.attribute "style" element));
  Compiler_typography.prose body;
  Soup.select "a[href]" body |> Soup.to_list
  |> List.iter (fun link ->
      let href = Option.get (Soup.attribute "href" link) |> String.lowercase_ascii in
      if List.exists (fun prefix -> String.starts_with ~prefix href) [ "https://"; "http://"; "//" ]
      then (
        Soup.set_attribute "rel" "nofollow" link;
        Soup.set_attribute "target" "_blank" link));
  let seen = Hashtbl.create 32 in
  Soup.select "*" body |> Soup.to_list
  |> List.filter (fun element ->
      List.mem (Soup.name element) [ "h1"; "h2"; "h3"; "h4"; "h5"; "h6" ])
  |> List.iter (fun heading ->
      let id =
        match Soup.attribute "id" heading with
        | Some id -> id
        | None ->
            let base = String.concat "" (Soup.texts heading) |> Compiler_util.slug in
            let rec unique index =
              let candidate = base ^ if index = 0 then "" else "-" ^ string_of_int index in
              if Hashtbl.mem seen candidate then unique (index + 1) else candidate
            in
            unique 0
      in
      Hashtbl.replace seen id ();
      Soup.set_attribute "id" id heading;
      let children = Soup.children heading |> Soup.to_list in
      let anchor = Soup.create_element ~attributes:[ ("href", "#" ^ id) ] "a" in
      List.iter (Soup.append_child anchor) children;
      Soup.append_child heading anchor);
  let html = Soup.children body |> Soup.to_list |> List.map Soup.to_string |> String.concat "" in
  let document = Soup.parse ("<body>" ^ html ^ "</body>") in
  let body = Soup.select_one "body" document |> Option.get in
  Soup.children body |> Soup.to_list |> List.map Soup.to_string |> String.concat ""

let render styles source =
  let markdown = Compiler_mdx.rewrite source in
  let document = Cmarkit.Doc.of_string ~strict:false markdown in
  let block context = function
    | Cmarkit.Block.Code_block (code, _) ->
        let label =
          match Cmarkit.Block.Code_block.info_string code with
          | None -> ""
          | Some (info, _) -> (
              match Cmarkit.Block.Code_block.language_of_info_string info with
              | Some (label, _) -> label
              | None -> "")
        in
        let code = Cmarkit.Block.Code_block.code code |> List.map fst |> String.concat "\n" in
        Cmarkit_renderer.Context.string context
          (Compiler_highlight.render styles ~language:label code ^ "\n");
        true
    | _ -> false
  in
  let renderer =
    Cmarkit_renderer.compose
      (Cmarkit_html.renderer ~safe:false ~backend_blocks:false ())
      (Cmarkit_renderer.make ~block ())
  in
  Cmarkit_renderer.doc_to_string renderer document |> normalize styles
