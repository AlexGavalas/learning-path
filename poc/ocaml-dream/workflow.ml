(* Publishing deliberately uses argv-based subprocesses, never shell commands. *)
let run program arguments =
  Printf.printf "+ %s\n%!" (String.concat " " (List.map Filename.quote (program :: arguments)));
  let process =
    Unix.create_process program
      (Array.of_list (program :: arguments))
      Unix.stdin Unix.stdout Unix.stderr
  in
  match snd (Unix.waitpid [] process) with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith ("Command failed: " ^ program)

let capture program arguments =
  let channel = Unix.open_process_args_in program (Array.of_list (program :: arguments)) in
  let buffer = Buffer.create 256 in
  (try
     while true do
       Buffer.add_char buffer (input_char channel)
     done
   with End_of_file -> ());
  match Unix.close_process_in channel with
  | Unix.WEXITED 0 -> Buffer.contents buffer
  | _ -> failwith ("Command failed: " ^ program)

let git arguments = capture "git" arguments
let paths text = String.split_on_char '\000' text |> List.filter (( <> ) "")
let unique paths = List.sort_uniq String.compare paths
let prefix = String.starts_with

let content path =
  Filename.check_suffix path ".mdx"
  && List.exists
       (fun collection -> prefix ~prefix:("src/content/" ^ collection ^ "/") path)
       [ "notes"; "summaries"; "blog" ]

let public path =
  prefix ~prefix:"public/" path
  && not (List.exists (prefix ~prefix:".") (String.split_on_char '/' path))

let source path = content path || public path
let staged () = git [ "diff"; "--cached"; "--name-only"; "-z"; "--no-renames" ] |> paths
let unstaged () = git [ "diff"; "--name-only"; "-z"; "--no-renames" ] |> paths
let untracked () = git [ "ls-files"; "--others"; "--exclude-standard"; "-z" ] |> paths

let changed () =
  unique ((git [ "diff"; "HEAD"; "--name-only"; "-z"; "--no-renames" ] |> paths) @ untracked ())

let read path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let write path text =
  let channel = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out channel) (fun () -> output_string channel text)

let update_timestamp ~date path =
  if Sys.file_exists path then (
    if (not (content path)) || (Unix.lstat path).Unix.st_kind <> Unix.S_REG then
      failwith ("Invalid content path: " ^ path);
    let lines = String.split_on_char '\n' (read path) in
    match lines with
    | "---" :: rest ->
        let rec frontmatter count result = function
          | [] -> failwith ("Unterminated frontmatter: " ^ path)
          | "---" :: body ->
              if count <> 1 then failwith ("Expected exactly one updated field: " ^ path);
              String.concat "\n" (List.rev ("---" :: result) @ body)
          | line :: tail ->
              if prefix ~prefix:"updated:" line then
                frontmatter (count + 1) (("updated: '" ^ date ^ "'") :: result) tail
              else frontmatter count (line :: result) tail
        in
        let updated = frontmatter 0 [ "---" ] rest in
        if updated <> read path then write path updated
    | _ -> failwith ("Missing frontmatter: " ^ path))

let today () =
  let date = Unix.localtime (Unix.time ()) in
  Printf.sprintf "%04d-%02d-%02d" (date.Unix.tm_year + 1900) (date.Unix.tm_mon + 1)
    date.Unix.tm_mday

let generated path =
  prefix ~prefix:"poc/ocaml-dream/content/" path
  || path = "poc/ocaml-dream/public/content.css"
  || prefix ~prefix:"poc/ocaml-dream/public/" path
     &&
     let original =
       String.sub path
         (String.length "poc/ocaml-dream/")
         (String.length path - String.length "poc/ocaml-dream/")
     in
     List.mem original
       (unique
          ((git [ "ls-files"; "-z"; "--"; "public" ] |> paths)
          @ (git [ "ls-tree"; "-r"; "--name-only"; "-z"; "HEAD"; "--"; "public" ] |> paths)
          @ untracked ()))

let reject_partial () =
  let partial = List.filter (fun path -> source path && List.mem path (unstaged ())) (staged ()) in
  if partial <> [] then
    failwith
      ("Partially staged content/assets; stage the complete files first: "
     ^ String.concat ", " partial)

let reject_unrelated_staged () =
  let unrelated = staged () |> List.filter (fun path -> not (source path || generated path)) in
  if unrelated <> [] then
    failwith ("Publish content separately from staged code changes: " ^ String.concat ", " unrelated)

let build ~check ~preview =
  let output = if preview then "poc/ocaml-dream/.preview" else "poc/ocaml-dream" in
  run "bash" [ "scripts/dream-artifacts.sh"; (if check then "check" else "build"); output ]

let stage_artifacts () =
  let files = changed () |> List.filter generated in
  if files <> [] then run "git" ([ "add"; "-A"; "--" ] @ files)

let prepare files =
  List.filter content files |> List.iter (update_timestamp ~date:(today ()));
  build ~check:false ~preview:false;
  build ~check:true ~preview:false

let native_files () =
  [ "poc/ocaml-dream"; "poc/ocaml-dream/browser-tests" ]
  |> List.concat_map (fun directory ->
      Sys.readdir directory |> Array.to_list
      |> List.filter (fun name -> List.mem (Filename.extension name) [ ".ml"; ".mli" ])
      |> List.map (Filename.concat directory))
  |> List.sort String.compare

let format ~check files =
  let files = if files = [] then native_files () else files in
  if files <> [] then
    run "bash"
      (("scripts/dream-format.sh" :: (if check then [ "--check" ] else [ "--inplace" ])) @ files)

let validate_commit_message message =
  let lines =
    String.split_on_char '\n' message |> List.filter (fun line -> not (prefix ~prefix:"#" line))
  in
  let header = match lines with line :: _ -> line | [] -> "" in
  if not (prefix ~prefix:"Merge " header || prefix ~prefix:"Revert \"" header) then (
    if String.length header > 100 then failwith "Commit header exceeds 100 characters";
    let index =
      match String.index_opt header ':' with
      | Some index -> index
      | None -> failwith "Expected type(scope): subject"
    in
    let kind = String.sub header 0 index in
    let kind =
      if String.ends_with ~suffix:"!" kind then String.sub kind 0 (String.length kind - 1) else kind
    in
    let kind =
      match String.index_opt kind '(' with
      | None -> kind
      | Some index ->
          if
            (not (String.ends_with ~suffix:")" kind))
            || index + 2 >= String.length kind
            || String.contains (String.sub kind (index + 1) (String.length kind - index - 2)) ')'
          then failwith "Commit scope must be nonempty and balanced";
          String.sub kind 0 index
    in
    if
      not
        (List.mem kind
           [
             "build";
             "chore";
             "ci";
             "content";
             "docs";
             "feat";
             "fix";
             "perf";
             "refactor";
             "revert";
             "style";
             "test";
           ])
    then failwith "Unsupported conventional commit type";
    if index + 2 >= String.length header || header.[index + 1] <> ' ' then
      failwith "Expected a nonempty subject after ': '";
    let subject = String.sub header (index + 2) (String.length header - index - 2) in
    if
      String.trim subject = ""
      || String.trim subject <> subject
      || String.ends_with ~suffix:"." subject
    then failwith "Commit subject must be trimmed, nonempty and omit a final period")

let pre_commit () =
  let staged_files = staged () in
  let native =
    List.filter
      (fun path ->
        prefix ~prefix:"poc/ocaml-dream/" path
        && List.mem (Filename.extension path) [ ".ml"; ".mli" ]
        && Sys.file_exists path)
      staged_files
  in
  if native <> [] then (
    format ~check:true native;
    run "bash" [ "scripts/dream-test.sh"; "unit" ];
    if List.exists (prefix ~prefix:"poc/ocaml-dream/browser-tests/") native then
      run "bash" [ "scripts/dream-test.sh"; "browser-unit" ]);
  let selected = List.filter source (staged ()) in
  if selected <> [] then (
    reject_partial ();
    let omitted = unique (unstaged () @ untracked ()) |> List.filter source in
    if omitted <> [] then
      failwith
        ("Unstaged content/assets would leak into generated artifacts; stage or stash them: "
       ^ String.concat ", " omitted);
    prepare selected;
    let existing = List.filter Sys.file_exists selected in
    if existing <> [] then run "git" ([ "add"; "--" ] @ existing);
    stage_artifacts ())

let publish ~dry_run =
  reject_unrelated_staged ();
  reject_partial ();
  let files = changed () |> List.filter source in
  if files = [] then print_endline "No content or public asset changes to publish."
  else if dry_run then (
    print_endline "Dry run: no content, artifacts, Git index, commits, or remotes will be changed.";
    List.iter print_endline files;
    print_endline
      "Plan: update timestamps; rebuild and check artifacts; run Dream E2E; stage only \
       content/assets/generated outputs; commit; push.")
  else (
    (* Publishing should never accidentally introduce the migration implementation. *)
    if
      not
        (List.mem "scripts/dream.sh" (git [ "ls-files"; "-z"; "--"; "scripts/dream.sh" ] |> paths))
    then failwith "Commit the workflow tooling before using the content publisher";
    prepare files;
    let snapshot () =
      unique ((git [ "ls-files"; "-z"; "--"; "src/content"; "public" ] |> paths) @ untracked ())
      |> List.filter source
      |> List.map (fun path ->
          (path, if Sys.file_exists path then Some (Digest.file path) else None))
    in
    let before = snapshot () in
    run "bash" [ "poc/ocaml-dream/test-visual.sh" ];
    if before <> snapshot () then
      failwith "Content changed during verification; rebuild before publishing";
    build ~check:true ~preview:false;
    run "git" ([ "add"; "-A"; "--" ] @ files);
    stage_artifacts ();
    reject_unrelated_staged ();
    run "git" [ "commit"; "-m"; "content: update published site" ];
    run "git" [ "push" ])

let preview () =
  if
    Sys.getenv_opt "VERCEL" <> None
    || Sys.getenv_opt "VERCEL_ENV" <> None
    || Sys.getenv_opt "DREAM_ENV" = Some "production"
  then failwith "Draft preview is local-only";
  build ~check:false ~preview:true;
  run "docker"
    [
      "build";
      "--file";
      "poc/ocaml-dream/Dockerfile.build";
      "--tag";
      "learning-path-dream-preview";
      "poc/ocaml-dream";
    ];
  print_endline "Local draft preview: http://localhost:8081 (Ctrl-C to stop)";
  run "docker"
    [
      "run";
      "--rm";
      "--read-only";
      "--init";
      "--publish";
      "127.0.0.1:8081:8080";
      "--env";
      "DREAM_PREVIEW=1";
      "--env";
      "DREAM_PREVIEW_CONTAINER=1";
      "--mount";
      "type=bind,source=" ^ Sys.getcwd ()
      ^ "/poc/ocaml-dream/.preview,target=/app/.preview,readonly";
      "learning-path-dream-preview";
    ]

let dev ~published ~port =
  if
    Sys.getenv_opt "VERCEL" <> None
    || Sys.getenv_opt "VERCEL_ENV" <> None
    || Sys.getenv_opt "DREAM_ENV" = Some "production"
  then failwith "Development is local-only";
  if port < 1 || port > 65535 then failwith "Port must be between 1 and 65535";
  Unix.execvp "bash"
    [|
      "bash";
      "scripts/dream-dev.sh";
      string_of_int port;
      (if published then "published" else "drafts");
    |]
