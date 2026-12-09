let () =
  try
    let root = Workflow.git [ "rev-parse"; "--show-toplevel" ] |> String.trim in
    Unix.chdir root;
    match Array.to_list Sys.argv with
    | [ _; "commit-msg"; path ] -> Workflow.validate_commit_message (Workflow.read path)
    | _ :: "format" :: arguments -> Workflow.format ~check:false arguments
    | _ :: "check-format" :: arguments -> Workflow.format ~check:true arguments
    | [ _; "test" ] -> Workflow.run "bash" [ "scripts/dream-test.sh"; "unit" ]
    | [ _; "build" ] -> Workflow.build ~check:false ~preview:false
    | [ _; "check" ] -> Workflow.build ~check:true ~preview:false
    | _ :: "dev" :: arguments ->
        let rec options published port = function
          | [] ->
              Workflow.dev ~published
                ~port:(Option.value ~default:(if published then 8080 else 8081) port)
          | "--published" :: rest -> options true port rest
          | "--port" :: value :: rest -> options published (Some (int_of_string value)) rest
          | _ -> failwith "Usage: scripts/dream.sh dev [--published] [--port PORT]"
        in
        options false None arguments
    | [ _; "preview" ] -> Workflow.preview ()
    | [ _; "prepare" ] -> Workflow.prepare (Workflow.changed () |> List.filter Workflow.source)
    | [ _; "pre-commit" ] -> Workflow.pre_commit ()
    | [ _; "publish" ] -> Workflow.publish ~dry_run:false
    | [ _; "publish"; "--dry-run" ] -> Workflow.publish ~dry_run:true
    | _ ->
        failwith
          "Usage: scripts/dream.sh build|check|dev [--published] [--port \
           PORT]|preview|prepare|pre-commit|publish [--dry-run]"
  with error ->
    prerr_endline (Printexc.to_string error);
    exit 1
