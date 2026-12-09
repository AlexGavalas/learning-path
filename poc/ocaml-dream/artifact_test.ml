let assert_true label value = if not value then failwith ("Artifact regression: " ^ label)

let rejected callback =
  try
    callback ();
    false
  with _ -> true

let () =
  assert_true "chained bullet normalization"
    (Artifact_support.without_bullet "- + nested" = "nested");
  let base = Filename.temp_file "dream-artifacts" "" in
  Unix.unlink base;
  Unix.mkdir base 0o755;
  let root = base ^ "/repo" and output = base ^ "/output" in
  let write = Artifact_support.write in
  let catalog lines =
    `Assoc
      [
        ("version", `Int 1);
        ( "entries",
          `List
            [
              `Assoc
                [
                  ("collection", `String "notes");
                  ("slug", `String "nested/tools");
                  ("search_text", `String lines);
                ];
              `Assoc
                [
                  ("collection", `String "blog");
                  ("slug", `String "blog");
                  ("search_text", `String "do not index blog");
                ];
            ] );
      ]
    |> Yojson.Safe.to_string
  in
  write (root ^ "/public/moon.svg") "<svg>original</svg>";
  write (root ^ "/public/.DS_Store") "ignored";
  write
    (output ^ "/content/catalog.json")
    (catalog
       "# Heading\n\n\
        ---\n\
        - [D2](https://d2lang.com)\n\
        +- More tools\n\
        100% coverage\n\
        snake_case\n\
        a\\b\n\
        🦊🐻 animals");
  Artifact_support.sync_assets ~root ~output ~check:false;
  Artifact_support.search_index ~output ~check:false;
  assert_true "filtered and normalized body lines"
    (Artifact_support.search_rows (Yojson.Safe.from_file (output ^ "/content/catalog.json"))
    = [
        [ "nested/tools"; "[D2](https://d2lang.com)" ];
        [ "nested/tools"; "More tools" ];
        [ "nested/tools"; "100% coverage" ];
        [ "nested/tools"; "snake_case" ];
        [ "nested/tools"; "a\\b" ];
        [ "nested/tools"; "🦊🐻 animals" ];
      ]);
  let index = output ^ "/content/search.sqlite" in
  let bytes = Artifact_support.read index in
  let modified = (Unix.stat index).Unix.st_mtime in
  Artifact_support.search_index ~output ~check:true;
  Artifact_support.sync_assets ~root ~output ~check:true;
  assert_true "check does not write" (modified = (Unix.stat index).Unix.st_mtime);
  Artifact_support.search_index ~output ~check:false;
  assert_true "deterministic rebuild" (bytes = Artifact_support.read index);
  write (output ^ "/content/catalog.json") (catalog "replacement line");
  assert_true "stale content fails"
    (rejected (fun () -> Artifact_support.search_index ~output ~check:true));
  assert_true "failed check leaves DB unchanged" (bytes = Artifact_support.read index);
  Artifact_support.search_index ~output ~check:false;
  Artifact_support.with_database ~readonly:true index (fun database ->
      assert_true "old rows removed"
        (Artifact_support.query database "SELECT line FROM notes_fts" []
        = [ [ "replacement line" ] ]));
  Unix.unlink (root ^ "/public/moon.svg");
  assert_true "obsolete asset detected"
    (rejected (fun () -> Artifact_support.sync_assets ~root ~output ~check:true));
  Artifact_support.sync_assets ~root ~output ~check:false;
  assert_true "obsolete asset deleted" (not (Sys.file_exists (output ^ "/public/moon.svg")));
  write (output ^ "/content/assets.json") "{\"files\":[{\"path\":\"../protected\"}]}";
  assert_true "unsafe inventory rejected"
    (rejected (fun () -> Artifact_support.sync_assets ~root ~output ~check:false));
  write index "corrupt";
  assert_true "corruption detected"
    (rejected (fun () -> Artifact_support.search_index ~output ~check:true));
  ignore (Unix.system ("rm -rf " ^ Filename.quote base));
  print_endline
    "Native artifacts passed: publication scope, nested slugs, parity, deterministic/read-only \
     checks, deletion and corruption"
