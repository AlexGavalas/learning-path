let () =
  try
    match Array.to_list Sys.argv with
    | [ _; "seed-preview"; root; output ] -> Artifact_support.seed_preview ~root ~output
    | _ :: "build-dev" :: root :: output :: flags when flags = [] || flags = [ "--published" ] ->
        let output = Compiler_export.resolved output in
        let prefix = Unix.realpath (root ^ "/poc/ocaml-dream") ^ "/.dev/" in
        if
          (not (String.starts_with ~prefix output))
          || not
               (Artifact_support.safe_path
                  (String.sub output (String.length prefix)
                     (String.length output - String.length prefix)))
        then failwith "Development artifacts must stay in the isolated .dev directory";
        let drafts = flags = [] in
        Compiler_export.validate_output
          { root; source = root ^ "/src/content"; output; drafts; check = false };
        Artifact_support.seed_development ~root ~output;
        Compiler_export.compile
          { root; source = root ^ "/src/content"; output; drafts; check = false };
        Artifact_support.sync_assets ~root ~output ~check:false;
        Artifact_support.search_index ~output ~check:false
    | [ _; (("build" | "check") as command); root; output ] ->
        let check = command = "check" in
        let drafts = output = root ^ "/poc/ocaml-dream/.preview" in
        if drafts && not check then Artifact_support.seed_preview ~root ~output;
        Compiler_export.compile { root; source = root ^ "/src/content"; output; drafts; check };
        Artifact_support.sync_assets ~root ~output ~check;
        Artifact_support.search_index ~output ~check
    | _ -> failwith "Usage: artifact (build|check|seed-preview) REPOSITORY OUTPUT"
  with error ->
    prerr_endline (Printexc.to_string error);
    exit 1
