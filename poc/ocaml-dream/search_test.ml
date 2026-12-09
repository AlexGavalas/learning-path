let assert_equal label expected actual =
  if expected <> actual then failwith ("Search regression: " ^ label)

let lines =
  [
    "[D2](https://github.com/d2lang/d2) - Diagram scripting language";
    "He said \"hello\" today";
    "100% coverage";
    "snake_case";
    "a\\b";
    "🦊🐻 animals";
  ]

let () =
  let database = Sqlite3.db_open ":memory:" in
  Fun.protect
    ~finally:(fun () -> ignore (Sqlite3.db_close database))
    (fun () ->
      Sqlite3.exec database
        "CREATE VIRTUAL TABLE notes_fts USING fts5(filename UNINDEXED, line, tokenize='trigram')"
      |> Sqlite3.Rc.check;
      List.iter
        (fun line ->
          Search.with_statement database "INSERT INTO notes_fts VALUES ('tools', ?)"
            (fun statement ->
              Sqlite3.bind_text statement 1 line |> Sqlite3.Rc.check;
              Sqlite3.step statement |> Sqlite3.Rc.check))
        lines;
      List.iter
        (fun query -> assert_equal query [ ("tools", List.hd lines) ] (Search.query database query))
        [ "d2"; "D2"; " d2 "; "d2l"; "https://github.com/d2lang/d2" ];
      List.iter
        (fun (query, expected) ->
          assert_equal query [ ("tools", expected) ] (Search.query database query))
        [
          ("%", "100% coverage");
          ("_", "snake_case");
          ("\\", "a\\b");
          ("🦊🐻", "🦊🐻 animals");
          ("\"hello\"", "He said \"hello\" today");
          ("\"", "He said \"hello\" today");
        ];
      List.iter
        (fun query -> assert_equal query [] (Search.query database query))
        [ ""; "   "; "d2\" OR \"diagram"; "diagram language"; "' OR 1=1 --" ]);
  let catalog = Filename.temp_file "dream-search-catalog" ".json" in
  let path = Filename.temp_file "dream-search-index" ".sqlite" in
  Fun.protect
    ~finally:(fun () ->
      Sys.remove catalog;
      if Sys.file_exists path then Sys.remove path)
    (fun () ->
      let digest = Digest.file catalog |> Digest.to_hex in
      let writable = Sqlite3.db_open path in
      Sqlite3.exec writable
        ("CREATE TABLE metadata (catalog_digest TEXT, version INTEGER);"
       ^ "INSERT INTO metadata VALUES ('" ^ digest ^ "', 1);"
       ^ "CREATE VIRTUAL TABLE notes_fts USING fts5(filename UNINDEXED, line, tokenize='trigram');"
        )
      |> Sqlite3.Rc.check;
      ignore (Sqlite3.db_close writable);
      let readonly = Search.open_index ~catalog_path:catalog ~path in
      assert_equal "read-only writes rejected" Sqlite3.Rc.READONLY
        (Sqlite3.exec readonly "INSERT INTO metadata VALUES ('bad', 1)");
      ignore (Sqlite3.db_close readonly);
      let channel = open_out catalog in
      output_string channel "changed";
      close_out channel;
      let rejected =
        try
          let stale = Search.open_index ~catalog_path:catalog ~path in
          ignore (Sqlite3.db_close stale);
          false
        with Failure _ -> true
      in
      assert_equal "stale index rejected" true rejected;
      Sys.remove path;
      let missing_rejected =
        try
          let missing = Search.open_index ~catalog_path:catalog ~path in
          ignore (Sqlite3.db_close missing);
          false
        with Sqlite3.Error _ -> true
      in
      assert_equal "missing index rejected" true missing_rejected;
      ());
  print_endline "Search tests passed: literal FTS/LIKE, Unicode, read-only and stale/missing index"
