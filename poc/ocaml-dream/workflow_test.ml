let assert_true label value = if not value then failwith ("Workflow regression: " ^ label)

let rejected callback =
  try
    callback ();
    false
  with Failure _ -> true

let () =
  List.iter Workflow.validate_commit_message
    [
      "content: update notes";
      "feat(search)!: simplify index\n\nBody";
      "Merge branch 'main'";
      "fix: handle quotes: safely";
    ];
  List.iter
    (fun message ->
      assert_true
        ("invalid conventional commit: " ^ message)
        (rejected (fun () -> Workflow.validate_commit_message message)))
    [
      "update notes";
      "unknown: subject";
      "fix:";
      "fix: ";
      "fix(): empty scope";
      "fix: trailing period.";
      "fix: trailing space ";
      "fix: " ^ String.make 100 'x';
    ];
  let original = Sys.getcwd () in
  let root = Filename.temp_file "dream-publish" "" in
  Unix.unlink root;
  Unix.mkdir root 0o755;
  Unix.chdir root;
  let run = Workflow.run in
  run "git" [ "init"; "--quiet" ];
  run "git" [ "config"; "user.name"; "Local test" ];
  run "git" [ "config"; "user.email"; "test@example.invalid" ];
  List.iter
    (fun path -> run "mkdir" [ "-p"; path ])
    [
      "src/content/notes";
      "src/content/blog";
      "src/content/summaries";
      "public";
      "poc/ocaml-dream/public";
    ];
  Workflow.write "public/asset.svg" "original asset";
  Workflow.write "poc/ocaml-dream/public/asset.svg" "original asset";
  let body =
    "---\n\
     title: 'Keep: punctuation'\n\
     created: '2020-01-01'\n\
     updated: '2020-01-01'\n\
     published: true\n\
     ---\n\n\
     ```js\n\
     const test = { updated: 'do not alter' };\n\
     ```\n"
  in
  let file = "src/content/blog/a file with spaces.mdx" in
  Workflow.write file body;
  Workflow.update_timestamp ~date:"2026-12-08" file;
  assert_true "only frontmatter timestamp changes"
    (Workflow.read file
    = Str.global_replace (Str.regexp_string "updated: '2020-01-01'") "updated: '2026-12-08'" body);
  let updated = Workflow.read file in
  Workflow.update_timestamp ~date:"2026-12-08" file;
  assert_true "timestamp update idempotent" (updated = Workflow.read file);
  run "git" [ "add"; "." ];
  run "git" [ "commit"; "--quiet"; "-m"; "test: fixture" ];
  Workflow.write file (updated ^ "new content\n");
  let before = Workflow.read file in
  let index = Workflow.git [ "write-tree" ] in
  Workflow.publish ~dry_run:true;
  assert_true "dry run leaves content and index unchanged"
    (Workflow.read file = before && Workflow.git [ "write-tree" ] = index);
  run "git" [ "add"; "--"; file ];
  Workflow.write file (before ^ "unstaged content\n");
  assert_true "partial staging rejected" (rejected Workflow.reject_partial);
  Workflow.write "code.ml" "unrelated";
  run "git" [ "add"; "code.ml" ];
  assert_true "unrelated staged work rejected" (rejected Workflow.reject_unrelated_staged);
  Workflow.write "src/content/notes/bad.mdx" "---\ntitle: Broken\n---\nBody";
  assert_true "missing timestamp rejected"
    (rejected (fun () -> Workflow.update_timestamp ~date:"2026-12-08" "src/content/notes/bad.mdx"));
  assert_true "all collections supported"
    (List.for_all Workflow.content
       [ "src/content/notes/a.mdx"; "src/content/blog/a.mdx"; "src/content/summaries/a.mdx" ]);
  assert_true "preview excluded from staging"
    (not (Workflow.generated "poc/ocaml-dream/.preview/content/catalog.json"));
  run "git" [ "reset"; "--quiet" ];
  Sys.remove "public/asset.svg";
  Sys.remove "poc/ocaml-dream/public/asset.svg";
  assert_true "removed asset recognized through HEAD"
    (Workflow.generated "poc/ocaml-dream/public/asset.svg");
  Workflow.stage_artifacts ();
  assert_true "only generated output staged"
    (Workflow.staged () = [ "poc/ocaml-dream/public/asset.svg" ]);
  assert_true "manual styles excluded"
    (not (Workflow.generated "poc/ocaml-dream/public/styles.css"));
  Unix.chdir original;
  run "rm" [ "-rf"; root ];
  print_endline
    "Native publishing passed: timestamp preservation, dry-run, partial staging and \
     unrelated-change protection"
