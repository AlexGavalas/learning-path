open Yojson.Safe.Util

let str value = `String value
let j = Yojson.Safe.to_string
let check label value = if not value then failwith label

let contains text part =
  try
    ignore (Str.search_forward (Str.regexp_string part) text 0);
    true
  with Not_found -> false

let read = Artifact_support.read
let root = Sys.getenv_opt "DREAM_REPO_ROOT" |> Option.value ~default:"/work"
let base = Sys.getenv_opt "DREAM_TEST_BASE_URL" |> Option.value ~default:"http://127.0.0.1:8080"
let preview = Array.exists (( = ) "--preview") Sys.argv
let smoke = Array.exists (( = ) "--smoke") Sys.argv
let embeds_only = Array.exists (( = ) "--embeds-only") Sys.argv
let navigation_only = Array.exists (( = ) "--navigation-only") Sys.argv
let update = Array.exists (( = ) "--update-baselines") Sys.argv

let () =
  Array.to_list Sys.argv |> List.tl
  |> List.iter (fun option ->
      if
        not
          (List.mem option
             [ "--preview"; "--smoke"; "--embeds-only"; "--navigation-only"; "--update-baselines" ])
      then failwith ("Unsupported test option: " ^ option));
  if
    update
    && (preview || smoke || embeds_only || navigation_only
       || match Sys.getenv_opt "CI" with None | Some "" -> false | _ -> true)
  then failwith "Baseline updates require the complete production suite outside CI"

let updates = ref []
let output = root ^ "/test-results/" ^ if preview then "dream-preview" else "dream"
let () = Artifact_support.mkdir output
let requests = ref 0

let request ?(meth = `GET) path =
  incr requests;
  let open Lwt.Infix in
  Lwt_main.run
    (Lwt.pick
       [
         ( Cohttp_lwt_unix.Client.call meth (Uri.of_string (base ^ path)) >>= fun (response, body) ->
           Cohttp_lwt.Body.to_string body >|= fun body ->
           ( Cohttp.Response.status response |> Cohttp.Code.code_of_status,
             Cohttp.Response.headers response,
             body ) );
         (Lwt_unix.sleep 10. >>= fun () -> Lwt.fail_with ("HTTP timeout: " ^ path));
       ])

let get path = request path
let header headers key = Cohttp.Header.get headers key

let html path =
  let status, _, body = get path in
  check ("HTTP 200: " ^ path) (status = 200);
  body

let escape value = String.concat "&#39;" (String.split_on_char '\'' (Compiler_util.escape value))

type article = {
  collection : string;
  slug : string;
  path : string;
  title : string;
  published : bool;
  body : string;
}

let articles =
  [ "notes"; "summaries"; "blog" ]
  |> List.concat_map (fun collection ->
      let directory = root ^ "/src/content/" ^ collection in
      Artifact_support.files directory ""
      |> List.filter (fun name -> Filename.check_suffix name ".mdx")
      |> List.map (fun name ->
          let metadata, body = Compiler_frontmatter.parse (read (directory ^ "/" ^ name)) in
          let slug =
            match metadata.slug with
            | Some slug -> slug
            | None ->
                let value =
                  Filename.remove_extension name |> String.split_on_char '/'
                  |> List.map Compiler_util.slug |> String.concat "/"
                in
                if String.ends_with ~suffix:"/index" value then
                  String.sub value 0 (String.length value - 6)
                else value
          in
          {
            collection;
            slug;
            title = metadata.title;
            published = metadata.published;
            body;
            path = "/" ^ (if collection = "summaries" then "summary" else collection) ^ "/" ^ slug;
          }))

let () =
  if not update then (
    let directory = root ^ "/poc/ocaml-dream/browser-tests/baselines" in
    let manifest =
      Yojson.Safe.from_file (directory ^ "/provenance.json") |> member "files" |> to_assoc
    in
    check "48 approved baseline files" (List.length manifest = 48);
    List.iter
      (fun (path, digest) ->
        check
          ("Baseline provenance mismatch: " ^ path)
          (Compiler_util.sha256 (read (directory ^ "/" ^ path)) = to_string digest))
      manifest)

let browser_instance : Cdp.t option ref = ref None

let tests = ref 0
and failures = ref []

let test name action =
  incr tests;
  try
    action ();
    Printf.printf "PASS %03d %s\n%!" !tests name
  with error ->
    failures := (name, Printexc.to_string error) :: !failures;
    Option.iter
      (fun instance ->
        try
          let document = Cdp.evaluate instance "document.documentElement.outerHTML" |> to_string in
          Artifact_support.write (output ^ "/failure-" ^ string_of_int !tests ^ ".html") document;
          Cdp.screenshot instance ~full:false (output ^ "/failure-" ^ string_of_int !tests ^ ".png")
        with _ -> ())
      !browser_instance;
    Printf.printf "FAIL %03d %s: %s\n%!" !tests name (Printexc.to_string error)

let browser =
  lazy
    (let instance = Cdp.start (output ^ "/chromium.log") in
     browser_instance := Some instance;
     instance)

let width = ref 1440
and height = ref 1000
and project = ref "desktop-no-js"

let fresh ?(javascript = false) ?(theme = "light") () =
  let browser = Lazy.force browser in
  Cdp.open_page browser ~width:!width ~height:!height ~javascript ~theme ~base;
  browser

let goto browser path = Cdp.goto browser (base ^ path)
let eval = Cdp.evaluate
let assert_ = Cdp.assert_js
let selector value = j (str value)

let count browser css expected =
  assert_ browser
    ("document.querySelectorAll(" ^ selector css ^ ").length===" ^ string_of_int expected)

let attribute browser css name expected =
  assert_ browser
    ("document.querySelector(" ^ selector css ^ ")?.getAttribute(" ^ selector name ^ ")==="
    ^ j (str expected))

let text browser css expected =
  assert_ browser
    ("document.querySelector(" ^ selector css ^ ")?.textContent.trim()===" ^ j (str expected))

let no_scripts browser = count browser "script" 0
let no_overflow browser = assert_ browser "document.documentElement.scrollWidth<=window.innerWidth"

let click_navigation browser css expected =
  browser.Cdp.loaded <- false;
  Cdp.click browser css;
  Cdp.wait browser (fun () ->
      eval browser ("location.pathname+location.search===" ^ j (str expected)) = `Bool true);
  Cdp.wait browser (fun () -> eval browser "document.readyState==='complete'" = `Bool true)

let wait_selector browser css =
  Cdp.wait browser (fun () ->
      eval browser ("!!document.querySelector(" ^ selector css ^ ")") = `Bool true)

let routes =
  [
    ("home", "/", true);
    ("search-results", "/?q=Go+by+Example", true);
    ("search-empty", "/?q=does-not-exist-visual-test", true);
    ("note", "/notes/golang", true);
    ("summaries", "/summaries", true);
    ("summary", "/summary/advanced-git-tips-and-tricks", true);
    ("blog", "/blog", true);
    ("blog-article", "/blog/node-test-runner-2024", true);
    ("banner-article", "/blog/advent-of-code-2024", true);
    ("mdx-demo", "/blog/nanostores-across-apps", true);
    ("design-patterns", "/summary/practical-design-patterns-in-js", false);
    ("not-found", "/missing-page", true);
  ]

let visual () =
  List.iter
    (fun theme ->
      List.iter
        (fun (name, path, full) ->
          test
            (!project ^ " screenshot " ^ name ^ " " ^ theme)
            (fun () ->
              let browser = fresh ~theme () in
              goto browser path;
              no_scripts browser;
              no_overflow browser;
              count browser "header" 1;
              count browser "nav[aria-label='Main navigation']" 1;
              let filename = name ^ "-" ^ theme ^ ".png" in
              let actual = output ^ "/" ^ !project ^ "-" ^ filename in
              Cdp.screenshot browser ~full actual;
              let expected =
                root ^ "/poc/ocaml-dream/browser-tests/baselines/" ^ !project ^ "/" ^ filename
              in
              if update then updates := (expected, actual) :: !updates
              else Screenshot.compare ~expected ~actual ~diff:(actual ^ ".diff.png")))
        routes)
    [ "light"; "dark" ]

let navigation () =
  test (!project ^ " native GET/POST forms, cookie and note navigation") (fun () ->
      let browser = fresh () in
      goto browser "/";
      Cdp.fill browser "input[name=q]" "Go by Example";
      click_navigation browser "button[type=submit].search-button" "/?q=Go+by+Example";
      wait_selector browser "a[href='/notes/golang']";
      click_navigation browser "button[aria-label='Switch to dark theme']" "/?q=Go+by+Example";
      wait_selector browser "button[aria-label='Switch to light theme']";
      let cookies = Cdp.page browser "Network.getCookies" [] |> member "cookies" |> to_list in
      check "theme cookie"
        (List.exists
           (fun cookie -> member "name" cookie = str "theme" && member "value" cookie = str "dark")
           cookies);
      click_navigation browser "a[href='/notes/golang']" "/notes/golang";
      text browser "h1" "Golang";
      count browser "button[aria-label='Switch to light theme']" 1);
  test (!project ^ " all navigation links work without JavaScript") (fun () ->
      let browser = fresh () in
      goto browser "/";
      List.iter
        (fun path ->
          click_navigation browser ("nav a[href='" ^ path ^ "']") path;
          attribute browser ("nav a[href='" ^ path ^ "']") "aria-current" "page";
          no_scripts browser)
        [ "/summaries"; "/blog"; "/" ])

(* Exercise the compositor snapshots with motion enabled, rather than only the
   settled DOM used by the no-JavaScript screenshot suite. Freeze the actual
   cross-document fade halfway through so the comparison is deterministic. *)
let navigation_snapshots () =
  List.iter
    (fun (source, destination, name) ->
      test
        (!project ^ " stable navigation snapshot " ^ name)
        (fun () ->
          let browser = fresh ~javascript:true () in
          ignore
            (Cdp.page browser "Emulation.setEmulatedMedia"
               [
                 ( "features",
                   `List
                     [
                       `Assoc
                         [ ("name", str "prefers-reduced-motion"); ("value", str "no-preference") ];
                     ] );
               ]);
          ignore
            (Cdp.page browser "Page.addScriptToEvaluateOnNewDocument"
               [
                 ( "source",
                   str
                     {|addEventListener('pagereveal', event => {
          if (!event.viewTransition) return;
          event.viewTransition.ready.then(() => {
            for (const animation of document.getAnimations()) {
              if (animation.animationName !== 'aurora') {
                animation.pause();
                animation.currentTime = animation.effect.getTiming().duration / 2;
              }
            }
            window.__navigationFrozen = true;
          });
        });|}
                 );
               ]);
          goto browser source;
          let clip =
            eval browser
              {|(() => {const r=document.querySelector('nav').getBoundingClientRect();return {x:Math.floor(r.x),y:Math.floor(r.y)+10,width:Math.floor(r.width),height:24,scale:1};})()|}
          in
          let capture path =
            let result =
              Cdp.page browser "Page.captureScreenshot"
                [ ("format", str "png"); ("fromSurface", `Bool true); ("clip", clip) ]
            in
            Artifact_support.write path (result |> member "data" |> to_string |> Base64.decode_exn)
          in
          let stem = output ^ "/" ^ !project ^ "-navigation-" ^ name in
          capture (stem ^ "-settled.png");
          click_navigation browser ("nav a[href='" ^ destination ^ "']") destination;
          Cdp.wait browser (fun () -> eval browser "window.__navigationFrozen===true" = `Bool true);
          ignore
            (Cdp.page browser "Input.dispatchMouseEvent"
               [ ("type", str "mouseMoved"); ("x", `Int 0); ("y", `Int 0) ]);
          (* Flush the paused animation's currentTime to the compositor. *)
          ignore
            (eval browser
               "new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => \
                resolve(true))))");
          capture (stem ^ "-transition.png");
          Screenshot.compare ~expected:(stem ^ "-settled.png") ~actual:(stem ^ "-transition.png")
            ~diff:(stem ^ "-diff.png");
          no_scripts browser))
    [ ("/", "/blog", "notes-to-blog"); ("/blog", "/", "blog-to-notes") ]

let parity () =
  List.iter
    (fun article ->
      test
        (!project ^ " publication and full content " ^ article.path)
        (fun () ->
          let status, _, body = get article.path in
          check "publication status" (status = if article.published then 200 else 404);
          if article.published then (
            List.iter
              (fun expected ->
                check ("Missing article metadata/body: " ^ expected) (contains body expected))
              [
                "<h1 class=\"article-title\">" ^ escape article.title ^ "</h1>";
                "<title>" ^ escape article.title ^ " | Learning Path</title>";
                "<link rel=\"canonical\" href=\"https://learning-path.dev" ^ article.path ^ "\">";
                "<meta property=\"og:url\" content=\"https://learning-path.dev" ^ article.path
                ^ "\">";
                "<meta name=\"twitter:url\" content=\"https://learning-path.dev" ^ article.path
                ^ "\">";
                "<meta name=\"description\" content=\"Learn stuff about software development\">";
                "https://learning-path.dev/images/splash.jpg";
                read
                  (root ^ "/poc/ocaml-dream/content/rendered/" ^ article.collection ^ "/"
                 ^ article.slug ^ ".html");
              ];
            let document = Soup.parse body in
            let ids =
              Soup.select "[id]" document |> Soup.to_list |> List.filter_map (Soup.attribute "id")
            in
            Soup.select "a[href]" document |> Soup.to_list
            |> List.iter (fun link ->
                match Soup.attribute "href" link with
                | Some href when String.starts_with ~prefix:"#" href ->
                    check
                      ("Missing heading fragment: " ^ href)
                      (List.mem (String.sub href 1 (String.length href - 1)) ids)
                | _ -> ());
            List.iter
              (fun forbidden ->
                check ("Article contains " ^ forbidden) (not (contains body forbidden)))
              [ "<script"; " style=\""; "published: true" ])
          else (
            check "draft metadata hidden"
              (not
                 (contains body ("<h1 class=\"article-title\">" ^ escape article.title ^ "</h1>")));
            check "404 noindex" (contains body "<meta name=\"robots\" content=\"noindex\">"))))
    articles;
  test (!project ^ " collection membership and draft privacy") (fun () ->
      List.iter
        (fun (collection, path) ->
          let body = html path in
          List.filter (fun a -> a.collection = collection) articles
          |> List.iter (fun article ->
              check
                ("collection membership " ^ article.path)
                (contains body ("href=\"" ^ article.path ^ "\"") = article.published)))
        [ ("notes", "/"); ("summaries", "/summaries"); ("blog", "/blog") ]);
  test (!project ^ " original asset bytes and content types") (fun () ->
      Artifact_support.files (root ^ "/public") ""
      |> List.iter (fun path ->
          let status, headers, body = get ("/" ^ path) in
          check ("asset " ^ path) (status = 200 && body = read (root ^ "/public/" ^ path));
          check "asset MIME"
            (not (contains (Option.value ~default:"" (header headers "content-type")) "text/html"));
          check "nosniff" (header headers "x-content-type-options" = Some "nosniff")));
  test (!project ^ " top-level canonical/social/browser metadata") (fun () ->
      let browser = fresh () in
      List.iter
        (fun path ->
          goto browser path;
          List.iter
            (fun (css, name, value) -> attribute browser css name value)
            [
              ("link[rel=canonical]", "href", "https://learning-path.dev" ^ path);
              ("link[rel=manifest]", "href", "/manifest.json");
              ("link[rel=search]", "href", "/opensearch.xml");
              ("meta[property='og:site_name']", "content", "Learning Path");
              ("meta[name='twitter:card']", "content", "summary_large_image");
              ("meta[name=theme-color]", "content", "#dedede");
            ])
        [ "/"; "/summaries"; "/blog" ]);
  test (!project ^ " OpenSearch legacy query") (fun () ->
      let browser = fresh () in
      goto browser "/?query=Go+by+Example";
      assert_ browser "document.querySelector('input[name=q]').value==='Go by Example'";
      count browser "a[href='/notes/golang']" 1;
      assert_ browser "document.title==='Go by Example | Learning Path'";
      attribute browser "link[rel=canonical]" "href" "https://learning-path.dev/");
  test (!project ^ " normalized/encoded URLs, query preservation and HEAD") (fun () ->
      let status, headers, _ = get "/notes/golang/?q=Go" in
      check "308 redirect" (status = 308 && header headers "location" = Some "/notes/golang?q=Go");
      check "encoded URL"
        (contains (html "/notes/%67olang?q=Go") "href=\"https://learning-path.dev/notes/golang\"");
      let status, headers, body = request ~meth:`HEAD "/notes/golang" in
      check "HEAD response"
        (status = 200 && body = ""
        && header headers "content-type" = Some "text/html; charset=utf-8"));
  test (!project ^ " private paths stay private") (fun () ->
      List.iter
        (fun path ->
          let status, _, _ = get path in
          check ("private path " ^ path) (status = 404))
        [
          "/content/catalog.json";
          "/content/assets.json";
          "/content/search.sqlite";
          "/.env";
          "/notes/%2e%2e%2fcontent/catalog.json";
        ]);
  test (!project ^ " MDX/code/banner and no-JS embed fallback") (fun () ->
      let browser = fresh () in
      goto browser "/summary/practical-design-patterns-in-js";
      text browser "h1" "Practical Design Patterns in JavaScript";
      assert_ browser "document.querySelectorAll('.note pre').length>8";
      count browser "[hidden] pre" 0;
      count browser ".article-banner .cell" 125;
      attribute browser ".back-link" "href" "/summaries";
      goto browser "/blog/nanostores-across-apps";
      count browser "iframe.stackblitz-embed" 1;
      assert_ browser "getComputedStyle(document.querySelector('iframe')).display==='none'";
      count browser ".note a[href*='stackblitz.com']" 1;
      assert_ browser
        "document.querySelector('.note').textContent.includes('export const $activeCell')";
      attribute browser ".back-link" "href" "/blog";
      no_scripts browser)

let source_lines body =
  String.split_on_char '\n' body
  |> List.filter (fun line ->
      line <> "" && line <> "---" && not (Str.string_match (Str.regexp "^#+[ \t]") line 0))
  |> List.map (fun line ->
      line
      |> Str.replace_first (Str.regexp "^-[ \t]*") ""
      |> Str.replace_first (Str.regexp "^\\(+-\\|+\\)[ \t]*") "")

let search () =
  List.iter
    (fun query ->
      test
        (!project ^ " literal search " ^ query)
        (fun () ->
          let browser = fresh () in
          goto browser "/";
          Cdp.fill browser "input[name=q]" query;
          Cdp.click browser "button[type=submit].search-button";
          Cdp.wait browser (fun () ->
              eval browser ("new URL(location.href).searchParams.get('q')===" ^ j (str query))
              = `Bool true);
          Cdp.wait browser (fun () -> eval browser "document.readyState==='complete'" = `Bool true);
          let expected =
            articles
            |> List.filter (fun a -> a.collection = "notes" && a.published)
            |> List.filter_map (fun article ->
                let lines =
                  source_lines article.body
                  |> List.filter (fun line ->
                      contains (Compiler_util.lower line) (Compiler_util.lower query))
                in
                if lines = [] then None else Some (article.title, lines))
          in
          count browser ".note-title" (List.length expected);
          List.iter
            (fun (title, lines) ->
              let expression =
                "Array.from(Array.from(document.querySelectorAll('.note-row')).find(e=>e.querySelector('.note-title').textContent==="
                ^ j (str title)
                ^ ").querySelectorAll('.snippets > li'),e=>e.textContent)"
              in
              check ("search snippets: " ^ title)
                (eval browser expression = `List (List.map str lines)))
            expected;
          no_scripts browser))
    [
      "d2";
      "D2";
      "d2l";
      "Go by Example";
      "%";
      "_";
      "\\";
      "\"";
      "d2\" OR \"diagram";
      "no-such-index-entry-123";
    ]

let drafts = List.filter (fun a -> not a.published) articles

let preview_checks () =
  List.iter
    (fun article ->
      test
        (!project ^ " draft SSR " ^ article.path)
        (fun () ->
          let status, headers, _ = get article.path in
          check "preview response"
            (status = 200 && header headers "x-robots-tag" = Some "noindex, nofollow");
          let browser = fresh () in
          goto browser article.path;
          attribute browser "meta[name=robots]" "content" "noindex";
          text browser "h1" article.title;
          assert_ browser
            "Array.from(document.querySelectorAll('.banner')).some(e=>e.textContent==='Draft — \
             unpublished')";
          assert_ browser "/\\S/.test(document.querySelector('.note').textContent)";
          no_scripts browser))
    drafts;
  test (!project ^ " clearly labelled drafts in collections") (fun () ->
      let browser = fresh () in
      List.iter
        (fun (collection, path) ->
          goto browser path;
          assert_ browser "document.body.textContent.includes('Local draft preview')";
          List.filter (fun a -> a.collection = collection) drafts
          |> List.iter (fun a ->
              text browser ("a[href='" ^ a.path ^ "'] .note-title") ("[Draft] " ^ a.title)))
        [ ("notes", "/"); ("summaries", "/summaries"); ("blog", "/blog") ]);
  test (!project ^ " draft demo fallback and native theme POST") (fun () ->
      let browser = fresh () in
      goto browser "/blog/new-html-css-features-h2-2025";
      count browser ".note a[href*='stackblitz.com']" 2;
      click_navigation browser "button[aria-label='Switch to dark theme']"
        "/blog/new-html-css-features-h2-2025";
      wait_selector browser "button[aria-label='Switch to light theme']";
      count browser "iframe.stackblitz-embed" 2;
      assert_ browser
        "Array.from(document.querySelectorAll('iframe')).every(e=>getComputedStyle(e).display==='none')";
      no_scripts browser);
  test (!project ^ " private preview artifacts") (fun () ->
      List.iter
        (fun path ->
          let status, _, _ = get path in
          check path (status = 404))
        [ "/.preview/content/catalog.json"; "/content/catalog.json"; "/content/search.sqlite" ])

let embeds () =
  test (!project ^ " isolated cross-origin embed execution") (fun () ->
      let path, count_ =
        if preview then ("/blog/new-html-css-features-h2-2025", 2)
        else ("/blog/nanostores-across-apps", 1)
      in
      let _, headers, _ = get path in
      check "frame CSP"
        (contains
           (Option.value ~default:"" (header headers "content-security-policy"))
           "frame-src https://stackblitz.com");
      check "COOP" (header headers "cross-origin-opener-policy" = Some "same-origin");
      check "COEP" (header headers "cross-origin-embedder-policy" = Some "credentialless");
      let browser = fresh ~javascript:true () in
      goto browser path;
      assert_ browser "crossOriginIsolated===true";
      count browser "iframe.stackblitz-embed" count_;
      no_scripts browser;
      assert_ browser
        "Array.from(document.querySelectorAll('iframe')).every(e=>e.allow==='cross-origin-isolated'&&e.title.endsWith('demo')&&new \
         URL(e.src).origin==='https://stackblitz.com'&&new \
         URL(e.src).searchParams.get('corp')==='1'&&new \
         URL(e.src).searchParams.get('embed')==='1'&&e.getBoundingClientRect().height>=520)";
      ignore (eval browser "document.querySelectorAll('iframe').forEach(e=>e.loading='eager');true");
      Cdp.wait browser (fun () ->
          List.fold_left
            (fun n (session, context_id) ->
              try
                if
                  eval browser ~session ~context_id "document.querySelector('#status')?.textContent"
                  = str "Embed JavaScript is running; isolated=true"
                then n + 1
                else n
              with _ -> n)
            0 browser.Cdp.execution_contexts
          >= count_);
      count browser ".note a[href*='stackblitz.com']" count_;
      no_overflow browser;
      let _, headers, _ = get "/notes/golang" in
      check "ordinary page not isolated" (header headers "cross-origin-embedder-policy" = None))

let () =
  let deadline = Unix.gettimeofday () +. 30. in
  while
    try
      let status, _, _ = get "/healthz" in
      status <> 200
    with _ -> true
  do
    if Unix.gettimeofday () > deadline then failwith "Dream is not ready";
    Cdp.pause 0.1
  done;
  Fun.protect
    ~finally:(fun () -> if Lazy.is_val browser then Cdp.stop (Lazy.force browser))
    (fun () ->
      List.iter
        (fun (name, w, h) ->
          project := name;
          width := w;
          height := h;
          if navigation_only then navigation_snapshots ()
          else if embeds_only then ()
          else if preview then preview_checks ()
          else if smoke then visual ()
          else (
            visual ();
            navigation ();
            navigation_snapshots ();
            parity ();
            search ()))
        (if smoke then [ ("desktop-no-js", 1440, 1000) ]
         else [ ("desktop-no-js", 1440, 1000); ("mobile-no-js", 390, 844) ]);
      if (not smoke) && not navigation_only then
        List.iter
          (fun (name, w, h) ->
            project := name;
            width := w;
            height := h;
            embeds ())
          [ ("desktop-embeds", 1440, 1000); ("mobile-embeds", 390, 844) ]);
  Printf.printf "%d native OCaml browser/HTTP checks; %d failures; %d HTTP requests\n%!" !tests
    (List.length !failures) !requests;
  if !failures <> [] then exit 1;
  if update then (
    check "Expected all 48 screenshots before updating baselines" (List.length !updates = 48);
    List.iter (fun (expected, actual) -> Artifact_support.write expected (read actual)) !updates;
    let directory = root ^ "/poc/ocaml-dream/browser-tests/baselines" in
    let files =
      !updates
      |> List.map (fun (expected, _) ->
          ( String.sub expected
              (String.length directory + 1)
              (String.length expected - String.length directory - 1),
            str (Compiler_util.sha256 (read expected)) ))
      |> List.sort compare
    in
    Artifact_support.write (directory ^ "/provenance.json")
      (Compiler_util.json 0
         (`Assoc
            [
              ( "description",
                str
                  "Reviewed native Chromium screenshot baselines; updated explicitly after the \
                   complete suite passed." );
              ("browser_bundle", str "mcr.microsoft.com/playwright:v1.65.2-noble");
              ( "image_digest",
                str "sha256:d25b33f3d4d72b7cdc149823ebe8ced8df5d9cd2ceb543cfc92e1bfac071d2e5" );
              ("revision", `Int 1255);
              ("platform", str "linux/arm64");
              ("files", `Assoc files);
            ])
      ^ "\n");
    print_endline "Updated 48 baselines explicitly; inspect the image changes before committing")
