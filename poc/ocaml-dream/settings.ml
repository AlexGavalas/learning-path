let preview =
  match Sys.getenv_opt "DREAM_PREVIEW" with
  | None | Some "0" -> false
  | Some "1" -> true
  | Some _ -> failwith "DREAM_PREVIEW must be 0 or 1"

let development = Sys.getenv_opt "DREAM_DEV" = Some "1"

let () =
  if
    (preview || development)
    && (Sys.getenv_opt "VERCEL" <> None
       || Sys.getenv_opt "VERCEL_ENV" <> None
       || Sys.getenv_opt "DREAM_ENV" = Some "production")
  then
    failwith
      (if preview then "Draft preview is local-only and cannot run in production"
       else "Development is local-only and cannot run in production")

let directory = if preview then ".preview" else "."

let interface =
  if development then
    if Sys.getenv_opt "DREAM_DEV_CONTAINER" = Some "1" then "0.0.0.0" else "127.0.0.1"
  else if preview && Sys.getenv_opt "DREAM_PREVIEW_CONTAINER" <> Some "1" then "127.0.0.1"
  else "0.0.0.0"
