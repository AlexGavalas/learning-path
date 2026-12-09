(* Portable, single-threaded OCaml supervisor. Polling works across Docker bind
   mounts, including editor atomic saves, without Node or platform watcher tools. *)
type change = Content | Assets | Code | Supervisor | Toolchain
type options = { root : string; port : int; drafts : bool }
type snapshot = (string * string) list

let project root = root ^ "/poc/ocaml-dream"
let starts prefix value = String.starts_with ~prefix value

let classify path =
  let local = "poc/ocaml-dream/" in
  if starts "src/content/" path && Filename.check_suffix path ".mdx" then Some Content
  else if starts "public/" path then Some Assets
  else if starts (local ^ "public/") path && path <> local ^ "public/content.css" then Some Assets
  else if
    List.mem path
      (List.map (( ^ ) local)
         [
           "learning_path_poc.opam";
           "learning_path_poc.opam.locked";
           "configure-apt.sh";
           "Dockerfile.build";
         ])
    || starts (local ^ "compiler-patches/") path
  then Some Toolchain
  else if List.mem path (List.map (( ^ ) local) [ "development.ml"; "dev_cli.ml" ]) then
    Some Supervisor
  else if starts (local ^ "compiler-data/") path then Some Code
  else if
    Filename.dirname path = "poc/ocaml-dream"
    && (List.mem (Filename.basename path) [ "dune"; "dune-project"; "dune-workspace" ]
       || List.mem (Filename.extension path) [ ".ml"; ".mli" ])
  then Some Code
  else None

let hidden name =
  starts "." name || name = "_build" || name = "_opam" || Filename.check_suffix name "~"

let scan root =
  let rec walk relative =
    let path = root ^ "/" ^ relative in
    try
      match (Unix.lstat path).Unix.st_kind with
      | Unix.S_DIR ->
          Sys.readdir path |> Array.to_list
          |> List.filter (fun name -> not (hidden name))
          |> List.concat_map (fun name -> walk (relative ^ "/" ^ name))
      | Unix.S_REG when classify relative <> None ->
          [ (relative, Digest.file path |> Digest.to_hex) ]
      | Unix.S_LNK when classify relative <> None -> [ (relative, "symlink:" ^ Unix.readlink path) ]
      | _ -> []
    with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) | Sys_error _ -> []
  in
  [ "src/content"; "public"; "poc/ocaml-dream" ] |> List.concat_map walk |> List.sort compare

let changed before after =
  List.sort_uniq String.compare (List.map fst before @ List.map fst after)
  |> List.filter (fun path -> List.assoc_opt path before <> List.assoc_opt path after)

let kinds paths = List.filter_map classify paths |> List.sort_uniq compare

let local_only () =
  if
    Sys.getenv_opt "VERCEL" <> None
    || Sys.getenv_opt "VERCEL_ENV" <> None
    || Sys.getenv_opt "DREAM_ENV" = Some "production"
  then failwith "Development is local-only and cannot run in production"

let log message = Printf.printf "[dream dev] %s\n%!" message

let pause seconds =
  try ignore (Unix.select [] [] [] seconds) with Unix.Unix_error (Unix.EINTR, _, _) -> ()

let rec mkdir path =
  if not (Sys.file_exists path) then (
    mkdir (Filename.dirname path);
    Unix.mkdir path 0o755)

let rec remove path =
  try
    if (Unix.lstat path).Unix.st_kind = Unix.S_DIR then (
      Sys.readdir path |> Array.iter (fun name -> remove (path ^ "/" ^ name));
      Unix.rmdir path)
    else Unix.unlink path
  with Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let copy source destination =
  let source_channel = open_in_bin source in
  Fun.protect
    ~finally:(fun () -> close_in_noerr source_channel)
    (fun () ->
      let target_channel = open_out_bin destination in
      Fun.protect
        ~finally:(fun () -> close_out_noerr target_channel)
        (fun () ->
          let buffer = Bytes.create 65536 in
          let rec loop () =
            let count = input source_channel buffer 0 (Bytes.length buffer) in
            if count > 0 then (
              output target_channel buffer 0 count;
              loop ())
          in
          loop ()))

let signal pid value = try Unix.kill pid value with Unix.Unix_error (Unix.ESRCH, _, _) -> ()

let finished pid =
  try fst (Unix.waitpid [ Unix.WNOHANG ] pid) <> 0
  with Unix.Unix_error (Unix.ECHILD, _, _) -> true

let terminate pid =
  if not (finished pid) then (
    signal pid Sys.sigterm;
    let deadline = Unix.gettimeofday () +. 2. in
    while (not (finished pid)) && Unix.gettimeofday () < deadline do
      pause 0.05
    done;
    if not (finished pid) then (
      signal pid Sys.sigkill;
      ignore (Unix.waitpid [] pid)))

let environment entries =
  Unix.environment () |> Array.to_list
  |> List.filter (fun value -> not (List.exists (fun (key, _) -> starts (key ^ "=") value) entries))
  |> fun inherited ->
  Array.of_list (List.map (fun (key, value) -> key ^ "=" ^ value) entries @ inherited)

let run_command ~stopping program arguments =
  let pid =
    Unix.create_process program
      (Array.of_list (program :: arguments))
      Unix.stdin Unix.stdout Unix.stderr
  in
  let rec wait () =
    if !stopping then (
      terminate pid;
      false)
    else
      try
        match Unix.waitpid [ Unix.WNOHANG ] pid with
        | 0, _ ->
            pause 0.05;
            wait ()
        | _, Unix.WEXITED 0 -> true
        | _ -> false
      with Unix.Unix_error (Unix.EINTR, _, _) -> wait ()
  in
  wait ()

let available port =
  let socket = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close socket)
    (fun () ->
      Unix.setsockopt socket Unix.SO_REUSEADDR true;
      Unix.bind socket (Unix.ADDR_INET (Unix.inet_addr_loopback, port)))

let responds port =
  let socket = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close socket)
    (fun () ->
      try
        Unix.connect socket (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
        let request =
          Bytes.of_string "GET / HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        in
        ignore (Unix.write socket request 0 (Bytes.length request));
        let readable, _, _ = Unix.select [ socket ] [] [] 0.2 in
        if readable = [] then false
        else
          let bytes = Bytes.create 64 in
          let count = Unix.read socket bytes 0 64 in
          let response = Bytes.sub_string bytes 0 count in
          starts "HTTP/1.1 200" response || starts "HTTP/1.0 200" response
      with Unix.Unix_error _ -> false)

type server = { pid : int; generation : string }

let run options =
  local_only ();
  if options.port < 1 || options.port > 65535 then failwith "Port must be between 1 and 65535";
  let root = Unix.realpath options.root in
  let directory = project root in
  let state = directory ^ "/.dev/port-" ^ string_of_int options.port in
  mkdir state;
  let lock = Unix.openfile (state ^ "/lock") [ Unix.O_CREAT; Unix.O_RDWR ] 0o600 in
  Unix.lockf lock Unix.F_TLOCK 0;
  available options.port;
  Unix.chdir directory;
  Sys.readdir state
  |> Array.iter (fun name -> if starts "generation-" name then remove (state ^ "/" ^ name));
  let build =
    match Sys.getenv_opt "DREAM_DEV_BUILD_DIR" with
    | None -> state ^ "/_build"
    | Some path -> if Filename.is_relative path then directory ^ "/" ^ path else path
  in
  let executable name = build ^ "/default/" ^ name ^ ".exe" in
  let stopping = ref false and active = ref None in
  let old_int = Sys.signal Sys.sigint (Sys.Signal_handle (fun _ -> stopping := true)) in
  let old_term = Sys.signal Sys.sigterm (Sys.Signal_handle (fun _ -> stopping := true)) in
  let launch generation =
    Unix.chdir generation;
    let env =
      environment
        [
          ("PORT", string_of_int options.port);
          ("DREAM_DEV", "1");
          ("DREAM_PREVIEW", if options.drafts then "1" else "0");
        ]
    in
    let pid =
      Fun.protect
        ~finally:(fun () -> Unix.chdir directory)
        (fun () ->
          Unix.create_process_env (generation ^ "/server")
            [| generation ^ "/server" |]
            env Unix.stdin Unix.stdout Unix.stderr)
    in
    let server = { pid; generation } in
    let deadline = Unix.gettimeofday () +. 5. in
    pause 0.15;
    let rec ready () =
      if !stopping || finished pid then false
      else if responds options.port then not (finished pid)
      else if Unix.gettimeofday () >= deadline then false
      else (
        pause 0.05;
        ready ())
    in
    if ready () then Some server
    else (
      terminate pid;
      None)
  in
  let rebuild ~compile expected =
    let generation = Filename.temp_file ~temp_dir:state "generation-" "" in
    Unix.unlink generation;
    Unix.mkdir generation 0o755;
    let discard () = remove generation in
    try
      let compiled =
        (not compile)
        || run_command ~stopping "dune"
             [
               "build";
               "--build-dir";
               build;
               "-j";
               "4";
               "./main.exe";
               "./artifact.exe";
               "./dev_cli.exe";
             ]
      in
      if not compiled then (
        discard ();
        log "OCaml build failed; keeping the last working server.";
        false)
      else
        let output = generation ^ if options.drafts then "/.preview" else "" in
        let arguments =
          [ "build-dev"; root; output ] @ if options.drafts then [] else [ "--published" ]
        in
        if not (run_command ~stopping (executable "artifact") arguments) then (
          discard ();
          log "Content/asset build failed; keeping the last working server.";
          false)
        else if !stopping || scan root <> expected then (
          discard ();
          log "Sources changed during the build; waiting for the latest save.";
          false)
        else (
          copy (executable "main") (generation ^ "/server");
          Unix.chmod (generation ^ "/server") 0o755;
          let previous = !active in
          Option.iter (fun server -> terminate server.pid) previous;
          active := None;
          match launch generation with
          | Some server ->
              active := Some server;
              Option.iter (fun server -> remove server.generation) previous;
              log
                (Printf.sprintf
                   "Ready at http://localhost:%d (%s). Refresh the browser to see changes."
                   options.port
                   (if options.drafts then "drafts included" else "published only"));
              true
          | None ->
              discard ();
              log "Server startup failed; restoring the last working generation.";
              Option.iter
                (fun server ->
                  active := launch server.generation;
                  if !active = None then remove server.generation)
                previous;
              false)
    with error ->
      discard ();
      log (Printexc.to_string error ^ "; keeping the last working server.");
      false
  in
  let result = ref 0 in
  Fun.protect
    ~finally:(fun () ->
      Option.iter
        (fun server ->
          terminate server.pid;
          remove server.generation)
        !active;
      Sys.set_signal Sys.sigint old_int;
      Sys.set_signal Sys.sigterm old_term;
      Unix.close lock;
      log "Stopped.")
    (fun () ->
      let observed = ref (scan root) in
      ignore (rebuild ~compile:true !observed);
      let built = ref !observed in
      let pending = ref [] and dirty_at = ref (Unix.gettimeofday ()) in
      log
        "Watching content, public assets, styles and OCaml sources (250 ms polling, 300 ms \
         debounce).";
      while not !stopping do
        pause 0.25;
        let now = scan root in
        if now <> !observed then (
          observed := now;
          dirty_at := Unix.gettimeofday ();
          pending := changed !built now);
        if !pending <> [] && Unix.gettimeofday () -. !dirty_at >= 0.3 then (
          let paths = !pending in
          pending := [];
          built := !observed;
          log ("Changed: " ^ String.concat ", " paths);
          if List.mem Toolchain (kinds paths) then (
            log "Toolchain configuration changed; rebuilding the development container.";
            result := 75;
            stopping := true)
          else
            let success = rebuild ~compile:true !observed in
            if success && List.mem Supervisor (kinds paths) then (
              Option.iter
                (fun server ->
                  terminate server.pid;
                  remove server.generation)
                !active;
              active := None;
              Unix.set_close_on_exec lock;
              Unix.execv (executable "dev_cli") Sys.argv));
        match !active with
        | Some server when finished server.pid ->
            active := None;
            remove server.generation;
            log "Server exited unexpectedly. Fix the source and save to restart."
        | _ -> ()
      done);
  !result
