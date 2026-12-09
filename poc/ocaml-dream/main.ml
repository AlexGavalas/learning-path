open Lwt.Syntax
open Content

let escape = Dream.html_escape

let page_csp =
  "default-src 'none'; style-src 'self'; font-src 'self'; img-src 'self' https:; form-action \
   'self'; base-uri 'none'; frame-ancestors 'none'"

let all_notes = Content.load ()
let collection_notes = Content.collection_notes all_notes

let search_index =
  Search.open_index
    ~catalog_path:(Settings.directory ^ "/content/catalog.json")
    ~path:(Settings.directory ^ "/content/search.sqlite")

let safe_return target =
  let path, _ = Dream.split_target target in
  let allowed =
    List.mem path [ "/"; "/summaries"; "/blog" ]
    || List.exists (fun note -> note_path note = path) all_notes
  in
  if allowed && not (String.exists (fun char -> char = '\\' || Char.code char < 32) target) then
    target
  else "/"

let theme request =
  match Dream.cookie ~prefix:None ~decrypt:false request "theme" with
  | Some "dark" -> "dark"
  | _ -> "light"

let layout request ?article ~noindex ~title body =
  let current_theme = theme request in
  let next_theme = if current_theme = "dark" then "light" else "dark" in
  let return_to = safe_return (Dream.target request) |> escape in
  let current_path, _ = Dream.split_target (Dream.target request) in
  let navigation =
    [ ("/", "Notes"); ("/summaries", "Summaries"); ("/blog", "Blog") ]
    |> List.map (fun (href, label) ->
        Printf.sprintf "<a class=\"site-link\" href=\"%s\"%s>%s</a>" href
          (if
             current_path = href
             || (href = "/" && String.starts_with ~prefix:"/notes/" current_path)
             || (href = "/summaries" && String.starts_with ~prefix:"/summary/" current_path)
             || (href = "/blog" && String.starts_with ~prefix:"/blog/" current_path)
           then " aria-current=\"page\""
           else "")
          label)
    |> String.concat ""
  in
  Printf.sprintf
    {|<!doctype html>
<html lang="en" class="%s" data-theme="%s">%s
<body><a class="skip-link" href="#main">Skip to content</a>
<div class="container"><header class="header">
<a class="logo" aria-label="Go to homepage" href="/"><span>Learning Path</span></a>
<form action="/api/theme-toggle" method="post" aria-label="Color theme">
%s<input type="hidden" name="return_to" value="%s">
<button class="button theme-switch" type="submit" aria-label="Switch to %s theme"><img src="/%s.svg" alt="%s" width="20" height="20"></button>
</form></header><nav class="navigation" aria-label="Main navigation">%s</nav><main class="page-content" id="main">%s</main></div>
</body></html>|}
    current_theme current_theme
    (Site.head ~path:current_path ~title ~theme:current_theme ~noindex:(noindex || Settings.preview)
       ?article ())
    (Dream.csrf_tag request) return_to next_theme
    (if current_theme = "light" then "moon" else "sun")
    (if current_theme = "light" then "Moon" else "Sun")
    navigation
    ((if Settings.preview then
        "<p class=\"banner\" role=\"status\">Local draft preview — unpublished content is visible \
         here. Production artifacts are unchanged.</p>"
      else "")
    ^ body)

let html request ?(status = `OK) ?article ~title body =
  Dream.html ~status (layout request ?article ~noindex:(status <> `OK) ~title body)

let note_card matches note =
  let display_title = (if note.draft then "[Draft] " else "") ^ note.title in
  let matching_lines =
    List.filter_map (fun (slug, line) -> if slug = note.slug then Some line else None) matches
  in
  let snippets =
    matching_lines |> List.map (fun line -> "<li>" ^ escape line ^ "</li>") |> String.concat ""
  in
  let date = if note.collection = Notes then note.updated else note.created in
  Printf.sprintf
    {|<li class="note-row"><a class="note-link" href="%s" aria-label="%s"><time datetime="%s">%s</time><span class="note-title">%s</span></a>%s</li>|}
    (note_path note) (escape display_title) date (short_date date) (escape display_title)
    (if snippets = "" then "" else "<ul class=\"snippets\">" ^ snippets ^ "</ul>")

let render_note_list matches notes =
  if notes = [] then "<p class=\"empty\">No notes found</p>"
  else "<ul class=\"notes\">" ^ (List.map (note_card matches) notes |> String.concat "") ^ "</ul>"

let index request =
  let query =
    (match Dream.query request "q" with
      | Some value -> value
      | None -> Option.value ~default:"" (Dream.query request "query"))
    |> String.trim
  in
  let matches = Search.query search_index query in
  let results =
    collection_notes Notes
    |> List.filter (fun note ->
        query = "" || List.exists (fun (slug, _) -> slug = note.slug) matches)
  in
  let summary =
    if query = "" then
      Printf.sprintf
        (if Settings.preview then "%d notes (including drafts)." else "%d published notes.")
        (List.length results)
    else Printf.sprintf "%d notes matching “%s”." (List.length results) query
  in
  let body =
    Printf.sprintf
      {|<section class="page-section"><h1 class="visually-hidden">%s</h1>
<p class="banner">Hey there. This is a place where I keep all the interesting stuff I come across. Feel free to explore. It is a WIP, so you can expect things to change.</p>
<p class="visually-hidden">%s</p><search><form class="search-form" action="/" method="get" aria-label="Search notes">
<div class="search-field"><label for="q">Search the notes</label>
<input id="q" name="q" type="search" value="%s" maxlength="200" placeholder="Javascript, CSS grid ..." autocomplete="off"
enterkeyhint="search" autocorrect="off" autocapitalize="none" spellcheck="false"></div>
<button class="button search-button" type="submit">Search</button></form></search>
%s</section>|}
      (if query = "" then "Notes" else "Search results")
      (escape summary) (escape query)
      (render_note_list matches results)
  in
  html request ~title:(if query = "" then "" else query) body

let listing collection request =
  let title, banner =
    match collection with
    | Summaries ->
        ( "Summaries",
          "This is where I will try to summarise the things I learn. Either from online courses or \
           from an interesting article I read, I keep the things I find interesting here." )
    | Blog -> ("Blog", "Stuff I've written about")
    | Notes -> ("Notes", "")
  in
  html request ~title
    ("<section class=\"page-section\"><h1 class=\"visually-hidden\">" ^ title
   ^ "</h1><p class=\"banner\">" ^ banner ^ "</p>"
    ^ render_note_list [] (collection_notes collection)
    ^ "</section>")

let not_found request =
  html request ~status:`Not_Found ~title:"Not found"
    "<section><h1 class=\"visually-hidden\">Page not found</h1><p class=\"banner\">Looks like you \
     reached a dead end ... Maybe try the path from the <a class=\"site-link\" \
     href=\"/\">start</a> ?</p></section>"

let article_banner note =
  if not (List.mem "banner" note.features) then ""
  else
    "<div class=\"article-banner-wrap\"><div class=\"article-banner\" aria-hidden=\"true\">"
    ^ (List.init 125 (fun _ -> "<div class=\"cell\"></div>") |> String.concat "")
    ^ "</div></div>"

let show_note note request =
  let* response =
    html request ~article:note ~title:note.title
      (Printf.sprintf
         {|<article class="article">%s<h1 class="article-title">%s</h1>
<div class="article-dates"><p>Created at <time datetime="%s">%s</time></p><span class="date-separator">||</span>
<p>Updated at <time datetime="%s">%s</time></p></div>%s
<div class="note">%s</div><a class="site-link back-link" href="%s">⇜ Back to %s</a></article>|}
         (if note.draft then "<p class=\"banner\">Draft — unpublished</p>" else "")
         (escape note.title) note.created (long_date note.created) note.updated
         (long_date note.updated) (article_banner note) note.html (collection_url note.collection)
         (match note.collection with Notes -> "home" | Summaries -> "summaries" | Blog -> "blog"))
  in
  let embeds =
    try
      ignore (Str.search_forward (Str.regexp_string "<iframe ") note.html 0);
      true
    with Not_found -> false
  in
  if embeds then (
    Dream.set_header response "Content-Security-Policy"
      (page_csp ^ "; frame-src https://stackblitz.com");
    Dream.set_header response "Cross-Origin-Opener-Policy" "same-origin";
    Dream.set_header response "Cross-Origin-Embedder-Policy" "credentialless";
    Dream.set_header response "Permissions-Policy"
      "cross-origin-isolated=(self \"https://stackblitz.com\")");
  Lwt.return response

let toggle_theme request =
  let* form = Dream.form request in
  match form with
  | `Ok fields ->
      let return_to =
        List.assoc_opt "return_to" fields |> Option.value ~default:"/" |> safe_return
      in
      let* response = Dream.redirect ~status:`See_Other request return_to in
      let next_theme = if theme request = "dark" then "light" else "dark" in
      Dream.set_cookie ~prefix:None ~encrypt:false ~http_only:true ~same_site:(Some `Lax)
        ~path:(Some "/") ~max_age:31536000. response request "theme" next_theme;
      Lwt.return response
  | _ ->
      html request ~status:`Bad_Request ~title:"Please try again"
        "<h1>Please try again</h1><p>The form expired or was invalid. <a href=\"/\">Return to the \
         notes</a>.</p>"

let security_headers next request =
  let* response = next request in
  let headers =
    [
      ("Content-Security-Policy", page_csp);
      ("X-Content-Type-Options", "nosniff");
      ("Referrer-Policy", "strict-origin-when-cross-origin");
      ("Cache-Control", "private, no-store");
    ]
    @ if Settings.preview then [ ("X-Robots-Tag", "noindex, nofollow") ] else []
  in
  List.iter
    (fun (name, value) ->
      if Dream.header response name = None then Dream.set_header response name value)
    headers;
  Lwt.return response

let secret_middleware =
  match (Sys.getenv_opt "DREAM_SECRET", Sys.getenv_opt "VERCEL") with
  | Some secret, _ when String.length secret >= 32 -> Dream.set_secret secret
  | _, Some _ -> failwith "Set DREAM_SECRET to a random secret of at least 32 characters on Vercel"
  | _ -> fun handler -> handler

let normalized_path path =
  if
    (not (String.starts_with ~prefix:"/" path))
    || String.starts_with ~prefix:"//" path
    || String.exists (fun char -> char = '\\' || char = '#' || Char.code char < 32) path
  then None
  else
    let parts = Dream.from_path path |> Dream.drop_trailing_slash in
    if
      List.exists
        (fun part ->
          part = "." || part = ".."
          || String.exists (fun char -> char = '/' || char = '\\' || Char.code char < 32) part)
        parts
    then None
    else Some (if parts = [] then "/" else Dream.to_path parts)

let get_page path request =
  match Assets.find path with
  | Some (mime, body) ->
      let headers =
        [
          ("Content-Type", mime);
          ( "Cache-Control",
            if Settings.development then "private, no-store" else "public, max-age=3600" );
        ]
      in
      let headers =
        if mime = "image/svg+xml" then
          ( "Content-Security-Policy",
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; sandbox" )
          :: headers
        else headers
      in
      Dream.respond ~headers body
  | None -> (
      match path with
      | "/" -> index request
      | "/summaries" -> listing Summaries request
      | "/blog" -> listing Blog request
      | "/healthz" -> Dream.respond "ok\n"
      | _ -> (
          match List.find_opt (fun note -> note_path note = path) all_notes with
          | Some note -> show_note note request
          | None -> not_found request))

let get_request request =
  let raw_path, query = Dream.split_target (Dream.target request) in
  match normalized_path raw_path with
  | None -> not_found request
  | Some path ->
      let known =
        List.mem path [ "/"; "/summaries"; "/blog"; "/healthz" ]
        || Assets.find path <> None
        || List.exists (fun note -> note_path note = path) all_notes
      in
      if known && path <> raw_path then
        Dream.redirect ~status:`Permanent_Redirect request
          (path ^ if query = "" then "" else "?" ^ query)
      else get_page path request

let head_requests next request =
  let* response = next request in
  if Dream.method_ request = `HEAD then (
    let* body = Dream.body response in
    Dream.set_header response "Content-Length" (string_of_int (String.length body));
    Dream.set_body response "";
    Lwt.return response)
  else Lwt.return response

let () =
  let port = Sys.getenv_opt "PORT" |> Option.value ~default:"8080" |> int_of_string in
  Dream.run ~interface:Settings.interface ~port
  @@ Dream.logger @@ head_requests @@ security_headers @@ secret_middleware @@ Dream.cookie_sessions
  @@ Dream.router
       [
         Dream.post "/api/theme-toggle" toggle_theme;
         Dream.get "/" get_request;
         Dream.get "/**" get_request;
         Dream.head "/" get_request;
         Dream.head "/**" get_request;
       ]
