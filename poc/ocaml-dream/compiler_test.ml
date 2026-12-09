let expect label value = if not value then failwith ("Compiler regression: " ^ label)

let rejects label callback =
  expect label
    (try
       callback ();
       false
     with _ -> true)

let contains text fragment =
  try
    ignore (Str.search_forward (Str.regexp_string fragment) text 0);
    true
  with Not_found -> false

let render text = Compiler_markdown.render (Hashtbl.create 32) text
let header = "---\ntitle: Test\ncreated: 2024-02-29\nupdated: 2026-12-08\npublished: true\n"
let article = header ^ "---\n# Hello\n\nBody\n"

let () =
  let metadata, body = Compiler_frontmatter.parse article in
  expect "YAML and body bytes"
    (metadata.title = "Test" && metadata.published && body = "# Hello\n\nBody\n");
  List.iter
    (fun (label, source) -> rejects label (fun () -> ignore (Compiler_frontmatter.parse source)))
    [
      ("duplicate metadata", header ^ "title: Duplicate\n---\n");
      ("unknown metadata", header ^ "unknown: nope\n---\n");
      ("invalid date", "---\ntitle: Test\ncreated: 2023-02-29\nupdated: 2026-12-08\n---\n");
      ( "quoted boolean",
        "---\ntitle: Test\ncreated: 2024-01-01\nupdated: 2024-01-01\npublished: 'false'\n---\n" );
      ("invalid YAML", "---\ntitle: [broken\n---\n");
      ("unknown feature", header ^ "features: [script]\n---\n");
    ];
  let metadata, _ =
    Compiler_frontmatter.parse
      "---\ntitle: >-\n  Multiple\n  lines\ncreated: '2024-01-01'\nupdated: '2024-01-01'\n---\n"
  in
  expect "YAML folded title and draft default"
    (metadata.title = "Multiple lines" && not metadata.published);
  expect "Unicode heading URLs and collisions"
    (let html = render "## Café & tea!\n\n## Café & tea!\n\n## Café & tea-1\n" in
     contains html "id=\"café--tea\""
     && contains html "id=\"café--tea-1\""
     && contains html "id=\"café--tea-1-1\"");
  expect "code shields MDX module syntax"
    (contains
       (render
          "```js\n\
           import Other from 'anything';\n\
           const x = { value: '<Widget />' };\n\
           ```\n\n\
           `<Widget /> { x }`\n")
       "import");
  List.iter
    (fun source -> rejects ("unsafe MDX: " ^ source) (fun () -> ignore (render source)))
    [
      "import Widget from './widget.js'\n\n<Widget />";
      "export const value = 1";
      "{secret}";
      "<Unknown />";
      "<script>alert(1)</script>";
      "<span onclick=\"alert(1)\">Click</span>";
      "<a href=\"javascript:alert(1)\">bad</a>";
      "<a href=\"java&#x73;cript:alert(1)\">bad</a>";
      "<!-- comment -->";
      "<iframe src=\"https://example.com\" />";
      "<span style=\"background:url(example)\">bad</span>";
      "<div>unclosed";
      "<span value={secret}>bad</span>";
    ];
  expect "clipboard wrapper keeps contents"
    (contains
       (render
          "import CopyToClipboard from \
           '../../components/copy-to-clipboard/copy-to-clipboard.astro';\n\n\
           <CopyToClipboard prefix=\"Example\">\n\n\
           ```js\n\
           const x = 1;\n\
           ```\n\n\
           </CopyToClipboard>\n")
       "data-language=\"js\"");
  List.iter
    (fun (component, source) ->
      let html =
        render
          ("import " ^ component ^ " from '"
          ^ List.assoc component Compiler_mdx.imports
          ^ "';\n\n<" ^ component ^ " />\n")
      in
      expect
        (component ^ " SSR fallback and embed")
        (contains html "requires JavaScript" && contains html "<iframe" && contains html source))
    (List.map (fun (key, (_, _, source)) -> (key, Compiler_util.escape source)) Compiler_mdx.demos);
  List.iter
    (fun (language, code) ->
      let html = Compiler_highlight.render (Hashtbl.create 32) ~language code in
      let document = Soup.parse html in
      let actual =
        Soup.select_one "code" document |> Option.get |> Soup.texts |> String.concat ""
      in
      expect (language ^ " exact code text") (actual = code);
      expect (language ^ " keyboard scroll") (contains html "tabindex=\"0\""))
    [
      ("js", "export const $activeCell = atom({ x: 0, y: 0 });");
      ("css", ".anchor {\n    position: absolute;\n}");
      ("jsx", "export default () => <div className=\"test\">Hello</div>;");
      ("vue", "<script setup>\nconst x = 1;\n</script>\n<template><p>{{ x }}</p></template>");
      ("haskell", "main = putStrLn \"Hello\"");
      ("bash", "echo \"$HOME\"\n\n# comment");
    ];
  List.iter
    (fun (language, code, target, color) ->
      let styles = Hashtbl.create 32 in
      let document = Compiler_highlight.render styles ~language code |> Soup.parse in
      let found =
        Soup.select "span" document |> Soup.to_list
        |> List.exists (fun element ->
            Compiler_util.trim (String.concat "" (Soup.texts element)) = target
            && List.exists
                 (fun name -> Hashtbl.find_opt styles name = Some ("color:" ^ color))
                 (Soup.classes element))
      in
      expect (language ^ " capture colour for " ^ target) found)
    [
      ("haskell", "main :: IO ()", "main", "#A6E22E");
      ("bash", "nmap 192.168.2.41", "192.168.2.41", "#AE81FF");
      ("vue", "<script setup>\nconst x = 1;\n</script>", "setup", "#A6E22E");
    ];
  expect "self-closing native elements stay empty"
    (contains (render "<span />After") "<span></span>After");
  expect "entity attributes survive once"
    (contains (render "<span title=\"A &amp; B\">Text</span>") "title=\"A &amp; B\"");
  expect "prose typography and URL autolinks"
    (let html = render "A 'quote' and \"double\" -- yes... https://example.com/test.\n" in
     contains html "‘quote’" && contains html "“double”" && contains html "— yes…"
     && contains html "href=\"https://example.com/test\"");
  rejects "unknown language does not silently lose highlighting" (fun () ->
      ignore (render "```unsupported-language\nhello\n```"));
  let base = Filename.temp_file "dream-compiler" "" in
  Unix.unlink base;
  Unix.mkdir base 0o755;
  Fun.protect
    ~finally:(fun () -> ignore (Unix.system ("rm -rf " ^ Filename.quote base)))
    (fun () ->
      let root = base ^ "/repo"
      and source = base ^ "/repo/src/content"
      and output = base ^ "/output" in
      List.iter
        (fun collection -> Compiler_util.mkdir (source ^ "/" ^ collection))
        [ "notes"; "summaries"; "blog" ];
      let write = Compiler_util.write in
      write (source ^ "/notes/published.mdx") article;
      write (source ^ "/notes/draft.mdx")
        "---\ntitle: Draft\ncreated: 2024-01-01\nupdated: 2024-01-01\n---\nSecret";
      let options = { Compiler_export.root; source; output; drafts = false; check = false } in
      Compiler_export.validate_output
        { options with drafts = true; output = root ^ "/poc/ocaml-dream/.dev/test/.preview" };
      Compiler_util.mkdir (root ^ "/poc/ocaml-dream/.dev");
      Unix.symlink (root ^ "/poc/ocaml-dream") (root ^ "/poc/ocaml-dream/.dev/escape");
      rejects "development symlinks cannot expose drafts in production" (fun () ->
          Compiler_export.validate_output
            { options with drafts = true; output = root ^ "/poc/ocaml-dream/.dev/escape" });
      Compiler_export.compile options;
      let catalog = Compiler_util.read (output ^ "/content/catalog.json") in
      expect "private draft omitted"
        ((not (contains catalog "Secret"))
        && not (Sys.file_exists (output ^ "/content/rendered/notes/draft.html")));
      Compiler_export.compile { options with check = true };
      expect "check does not rewrite"
        (catalog = Compiler_util.read (output ^ "/content/catalog.json"));
      write (source ^ "/notes/broken.mdx") (header ^ "slug: published\n---\nDuplicate");
      rejects "route collisions include source paths" (fun () -> Compiler_export.compile options);
      expect "validation failure preserves outputs"
        (catalog = Compiler_util.read (output ^ "/content/catalog.json"));
      Unix.unlink (source ^ "/notes/broken.mdx");
      write (output ^ "/content/rendered/notes/obsolete.html") "old";
      rejects "read-only check catches stale files" (fun () ->
          Compiler_export.compile { options with check = true });
      expect "check leaves stale file untouched"
        (Sys.file_exists (output ^ "/content/rendered/notes/obsolete.html"));
      Compiler_export.compile options;
      expect "obsolete files removed"
        (not (Sys.file_exists (output ^ "/content/rendered/notes/obsolete.html")));
      Compiler_export.compile { options with drafts = true };
      expect "preview includes drafts"
        (contains (Compiler_util.read (output ^ "/content/rendered/notes/draft.html")) "Secret");
      rejects "preview cannot replace production" (fun () ->
          Compiler_export.compile { options with drafts = true; output = root ^ "/poc/ocaml-dream" }));
  print_endline
    "Native compiler passed: YAML, Unicode URLs, restricted MDX, demos, TextMate captures, draft \
     privacy, deterministic checks and stale outputs"
