let () =
  try
    match Array.to_list Sys.argv with
    | [ _; root; port; mode ] when mode = "drafts" || mode = "published" ->
        exit (Development.run { root; port = int_of_string port; drafts = mode = "drafts" })
    | _ -> failwith "Usage: dev_cli REPOSITORY PORT (drafts|published)"
  with error ->
    prerr_endline (Printexc.to_string error);
    exit 1
