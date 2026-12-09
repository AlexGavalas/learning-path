let description = "Learn stuff about software development"
let name = "Learning Path"
let escape = Dream.html_escape

let origin =
  let uri =
    Sys.getenv_opt "SITE_URL" |> Option.value ~default:"https://learning-path.dev/" |> Uri.of_string
  in
  if
    (not (List.mem (Uri.scheme uri) [ Some "http"; Some "https" ]))
    || Uri.host uri = None
    || Uri.userinfo uri <> None
    || Uri.query uri <> []
    || Uri.fragment uri <> None
    || not (List.mem (Uri.path uri) [ ""; "/" ])
  then
    failwith
      "SITE_URL must be an absolute HTTP(S) origin with no credentials, path, query or fragment";
  Uri.with_path uri "/"

let absolute path = Uri.with_path origin path |> Uri.to_string
let title value = if value = "" then name else value ^ " | " ^ name

let head ~path ~title:page_title ~theme ~noindex ?article () =
  let title = title page_title |> escape in
  let canonical = absolute path |> escape in
  let image = absolute "/images/splash.jpg" |> escape in
  let kind, dates =
    match article with
    | None -> ("website", "")
    | Some (note : Content.note) ->
        ( "article",
          Printf.sprintf
            "<meta property=\"article:published_time\" content=\"%sT00:00:00Z\"><meta \
             property=\"article:modified_time\" content=\"%sT00:00:00Z\">"
            (escape note.created) (escape note.updated) )
  in
  Printf.sprintf
    {|<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>%s</title><meta name="description" content="%s">
<link rel="icon" href="/favicons/favicon-32x32.png" sizes="any">
<link rel="apple-touch-icon" sizes="180x180" href="/favicons/apple-touch-icon.png">
<link rel="manifest" href="/manifest.json"><link rel="canonical" href="%s">
<link rel="search" type="application/opensearchdescription+xml" href="/opensearch.xml" title="Note search">
<meta property="og:site_name" content="Learning Path"><meta property="og:type" content="%s">
<meta property="og:title" content="%s"><meta property="og:description" content="%s">
<meta property="og:image" content="%s"><meta property="og:url" content="%s">
<meta name="twitter:card" content="summary_large_image"><meta name="twitter:url" content="%s">
<meta name="twitter:title" content="%s"><meta name="twitter:description" content="%s"><meta name="twitter:image" content="%s">
<meta name="theme-color" content="%s">%s%s
<link rel="preload" href="/fonts/lexend-latin-400-normal.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="/styles.css"><link rel="stylesheet" href="/content.css"><link rel="stylesheet" href="/article-banner.css">
<noscript><link rel="stylesheet" href="/no-script.css"></noscript>
</head>|}
    title description canonical kind title description image canonical canonical title description
    image
    (if theme = "dark" then "#1d1d1d" else "#dedede")
    dates
    (if noindex then "<meta name=\"robots\" content=\"noindex\">" else "")
