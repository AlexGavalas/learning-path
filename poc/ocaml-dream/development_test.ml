let expect label value = if not value then failwith ("Development regression: " ^ label)

let rejects callback =
  try
    callback ();
    false
  with _ -> true

let write path text =
  Development.mkdir (Filename.dirname path);
  Workflow.write path text

let () =
  List.iter
    (fun (path, expected) -> expect path (Development.classify path = expected))
    [
      ("src/content/notes/nested/new.mdx", Some Development.Content);
      ("public/images/new.png", Some Development.Assets);
      ("poc/ocaml-dream/public/styles.css", Some Development.Assets);
      ("poc/ocaml-dream/main.ml", Some Development.Code);
      ("poc/ocaml-dream/compiler-data/monokai.json", Some Development.Code);
      ("poc/ocaml-dream/development.ml", Some Development.Supervisor);
      ("poc/ocaml-dream/learning_path_poc.opam", Some Development.Toolchain);
      ("poc/ocaml-dream/Dockerfile.build", Some Development.Toolchain);
      ("poc/ocaml-dream/Dockerfile", None);
      ("poc/ocaml-dream/learning_path_poc.opam.locked", Some Development.Toolchain);
      ("poc/ocaml-dream/configure-apt.sh", Some Development.Toolchain);
      ("poc/ocaml-dream/compiler-patches/fix.patch", Some Development.Toolchain);
      ("poc/ocaml-dream/content/catalog.json", None);
      ("poc/ocaml-dream/public/content.css", None);
      ("poc/ocaml-dream/.dev/generated.mdx", None);
    ];
  let root = Filename.temp_file "dream-dev" "" in
  Unix.unlink root;
  Unix.mkdir root 0o755;
  Fun.protect
    ~finally:(fun () -> Development.remove root)
    (fun () ->
      let path = "src/content/notes/one.mdx" in
      let empty = Development.scan root in
      write (root ^ "/" ^ path) "first";
      let first = Development.scan root in
      expect "new files detected" (Development.changed empty first = [ path ]);
      let original_time = (Unix.stat (root ^ "/" ^ path)).Unix.st_mtime in
      write (root ^ "/" ^ path ^ ".tmp") "other";
      Unix.rename (root ^ "/" ^ path ^ ".tmp") (root ^ "/" ^ path);
      Unix.utimes (root ^ "/" ^ path) original_time original_time;
      let second = Development.scan root in
      expect "atomic save with same size and timestamp detected"
        (Development.changed first second = [ path ]);
      write (root ^ "/poc/ocaml-dream/.dev/port-8081/generation/content.md") "ignored";
      write (root ^ "/poc/ocaml-dream/_build/default/main.ml") "ignored";
      write (root ^ "/poc/ocaml-dream/content/catalog.json") "ignored";
      expect "generated outputs do not cause rebuild loops" (Development.scan root = second);
      Unix.rename (root ^ "/" ^ path) (root ^ "/src/content/notes/renamed.mdx");
      let renamed = Development.scan root in
      expect "renames detect old and new paths"
        (List.length (Development.changed second renamed) = 2);
      Unix.unlink (root ^ "/src/content/notes/renamed.mdx");
      expect "deletions detected"
        (Development.changed renamed (Development.scan root) = [ "src/content/notes/renamed.mdx" ]);
      write (root ^ "/public/fresh.txt") "fresh";
      write (root ^ "/poc/ocaml-dream/public/removed.txt") "stale copy";
      write (root ^ "/poc/ocaml-dream/public/styles.css") "body {}";
      write
        (root ^ "/poc/ocaml-dream/content/assets.json")
        "{\"files\":[{\"path\":\"removed.txt\"}]}";
      let output = root ^ "/output" in
      Artifact_support.seed_development ~root ~output;
      Artifact_support.sync_assets ~root ~output ~check:false;
      expect "removed assets are not resurrected by development seeding"
        (not (Sys.file_exists (output ^ "/public/removed.txt")));
      expect "current root asset and app stylesheet copied"
        (Workflow.read (output ^ "/public/fresh.txt") = "fresh"
        && Workflow.read (output ^ "/public/styles.css") = "body {}");
      let copied = root ^ "/copy" in
      Development.copy (output ^ "/public/fresh.txt") copied;
      expect "immutable generation copy" (Workflow.read copied = "fresh");
      expect "failed subprocess reported"
        (not (Development.run_command ~stopping:(ref false) "/bin/false" []));
      let pid =
        Unix.create_process "/bin/sleep" [| "sleep"; "30" |] Unix.stdin Unix.stdout Unix.stderr
      in
      Development.terminate pid;
      expect "child terminated and reaped" (Development.finished pid));
  let socket = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.bind socket (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  let port =
    match Unix.getsockname socket with Unix.ADDR_INET (_, port) -> port | _ -> assert false
  in
  expect "occupied port detected" (rejects (fun () -> Development.available port));
  Unix.close socket;
  print_endline
    "Native development passed: change classification, atomic saves, renames/deletions, ignored \
     outputs, asset deletion, immutable copies, process cleanup and port conflicts"
