let mime path =
  match String.lowercase_ascii (Filename.extension path) with
  | ".css" -> "text/css; charset=utf-8"
  | ".svg" -> "image/svg+xml"
  | ".png" -> "image/png"
  | ".jpg" | ".jpeg" -> "image/jpeg"
  | ".ico" -> "image/x-icon"
  | ".woff2" -> "font/woff2"
  | ".json" -> "application/manifest+json"
  | ".xml" -> "application/opensearchdescription+xml"
  | ".txt" -> "text/plain; charset=utf-8"
  | _ -> "application/octet-stream"

(* Exact allowlist assembled from public files, never a request-controlled filesystem path. *)
let files =
  let rec walk relative =
    let directory =
      if relative = "" then Settings.directory ^ "/public"
      else Settings.directory ^ "/public/" ^ relative
    in
    Sys.readdir directory |> Array.to_list |> List.sort String.compare
    |> List.concat_map (fun name ->
        if String.starts_with ~prefix:"." name then []
        else
          let relative = if relative = "" then name else relative ^ "/" ^ name in
          let filename = Settings.directory ^ "/public/" ^ relative in
          match (Unix.lstat filename).Unix.st_kind with
          | Unix.S_DIR -> walk relative
          | Unix.S_REG -> [ ("/" ^ relative, (mime filename, Content.read_file filename)) ]
          | _ -> [])
  in
  walk ""

let find path = List.assoc_opt path files
