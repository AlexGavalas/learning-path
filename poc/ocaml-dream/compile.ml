let () =
  Printexc.record_backtrace true;
  try
    let root = ref (Sys.getcwd ())
    and source = ref None
    and output = ref None
    and drafts = ref false
    and check = ref false in
    Arg.parse
      [
        ("--root", Arg.Set_string root, "Repository root");
        ( "--source-dir",
          Arg.String (fun value -> source := Some value),
          "Authoritative collection root" );
        ("--output-dir", Arg.String (fun value -> output := Some value), "Isolated generated output");
        ("--drafts", Arg.Set drafts, "Local draft preview only");
        ("--check", Arg.Set check, "Read-only freshness check");
      ]
      (fun argument -> failwith ("Unexpected argument: " ^ argument))
      "Native Learning Path content compiler";
    let root = Unix.realpath !root in
    Compiler_export.compile
      {
        root;
        source = Option.value ~default:(root ^ "/src/content") !source;
        output = Option.value ~default:(root ^ "/poc/ocaml-dream") !output;
        drafts = !drafts;
        check = !check;
      }
  with error ->
    prerr_endline (Printexc.to_string error);
    if Sys.getenv_opt "DREAM_COMPILER_DEBUG" = Some "1" then
      prerr_endline (Printexc.get_backtrace ());
    exit 1
