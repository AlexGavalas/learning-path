(* Chromium's native DevTools pipe protocol: NUL-delimited JSON on fds 3/4.
   No Node driver, WebSocket service or npm packages are required. *)
let json value = Yojson.Safe.to_string value
let object_ fields = `Assoc fields
let member name value = Yojson.Safe.Util.member name value
let string value = Yojson.Safe.Util.to_string value
let bool value = Yojson.Safe.Util.to_bool value
let pause seconds = ignore (Unix.select [] [] [] seconds)

type t = {
  pid : int;
  input : Unix.file_descr;
  output : Unix.file_descr;
  mutable buffer : string;
  mutable serial : int;
  replies : (int, Yojson.Safe.t) Hashtbl.t;
  mutable session : string;
  mutable context : string;
  mutable loaded : bool;
  mutable frame_sessions : string list;
  mutable execution_contexts : (string * int) list;
  log : string;
}

let send browser ?session method_ fields =
  browser.serial <- browser.serial + 1;
  let fields =
    [ ("id", `Int browser.serial); ("method", `String method_); ("params", object_ fields) ]
    @ match session with None -> [] | Some id -> [ ("sessionId", `String id) ]
  in
  let bytes = Bytes.of_string (json (object_ fields) ^ "\000") in
  let rec write offset =
    if offset < Bytes.length bytes then
      let count = Unix.write browser.output bytes offset (Bytes.length bytes - offset) in
      write (offset + count)
  in
  write 0;
  browser.serial

let fixture =
  "<!doctype html><html lang=\"en\"><head><title>Embed fixture</title></head><body><p \
   id=\"status\">Loading</p><script>document.getElementById('status').textContent = 'Embed \
   JavaScript is running; isolated=' + crossOriginIsolated;</script></body></html>"

let handle browser message =
  match member "id" message with
  | `Int id -> Hashtbl.replace browser.replies id message
  | _ -> (
      let parameters = member "params" message in
      let session =
        match member "sessionId" message with `String value -> value | _ -> browser.session
      in
      match member "method" message with
      | `String "Page.loadEventFired" when session = browser.session -> browser.loaded <- true
      | `String "Runtime.executionContextCreated" ->
          let context = member "context" parameters in
          if context |> member "auxData" |> member "isDefault" = `Bool true then
            browser.execution_contexts <-
              (session, member "id" context |> Yojson.Safe.Util.to_int)
              :: browser.execution_contexts
      | `String "Runtime.executionContextDestroyed" ->
          let id = member "executionContextId" parameters |> Yojson.Safe.Util.to_int in
          browser.execution_contexts <-
            List.filter
              (fun (owner, context) -> owner <> session || context <> id)
              browser.execution_contexts
      | `String "Runtime.executionContextsCleared" ->
          browser.execution_contexts <-
            List.filter (fun (owner, _) -> owner <> session) browser.execution_contexts
      | `String "Target.attachedToTarget" ->
          let child = member "sessionId" parameters |> string in
          browser.frame_sessions <- child :: browser.frame_sessions;
          ignore (send browser ~session:child "Runtime.enable" []);
          ignore
            (send browser ~session:child "Fetch.enable"
               [
                 ( "patterns",
                   `List [ object_ [ ("urlPattern", `String "https://stackblitz.com/*") ] ] );
               ]);
          ignore (send browser ~session:child "Runtime.runIfWaitingForDebugger" [])
      | `String "Fetch.requestPaused" ->
          let url = parameters |> member "request" |> member "url" |> string in
          if String.starts_with ~prefix:"https://stackblitz.com/" url then
            ignore
              (send browser ~session "Fetch.fulfillRequest"
                 [
                   ("requestId", member "requestId" parameters);
                   ("responseCode", `Int 200);
                   ( "responseHeaders",
                     `List
                       (List.map
                          (fun (name, value) ->
                            object_ [ ("name", `String name); ("value", `String value) ])
                          [
                            ("Content-Type", "text/html");
                            ("Cross-Origin-Embedder-Policy", "credentialless");
                            ("Cross-Origin-Resource-Policy", "cross-origin");
                          ]) );
                   ("body", `String (Base64.encode_string fixture));
                 ])
          else
            ignore
              (send browser ~session "Fetch.continueRequest"
                 [ ("requestId", member "requestId" parameters) ])
      | _ -> ())

let read browser deadline =
  let rec next () =
    match String.index_opt browser.buffer '\000' with
    | Some index ->
        let message = String.sub browser.buffer 0 index in
        browser.buffer <-
          String.sub browser.buffer (index + 1) (String.length browser.buffer - index - 1);
        Yojson.Safe.from_string message |> handle browser
    | None ->
        let timeout = max 0. (deadline -. Unix.gettimeofday ()) in
        if timeout = 0. then failwith ("Chromium timed out; see " ^ browser.log);
        let ready, _, _ = Unix.select [ browser.input ] [] [] timeout in
        if ready = [] then failwith ("Chromium timed out; see " ^ browser.log);
        let bytes = Bytes.create 65536 in
        let count = Unix.read browser.input bytes 0 (Bytes.length bytes) in
        if count = 0 then failwith ("Chromium pipe closed; see " ^ browser.log);
        browser.buffer <- browser.buffer ^ Bytes.sub_string bytes 0 count;
        next ()
  in
  next ()

let call browser ?session method_ fields =
  let id = send browser ?session method_ fields in
  let deadline = Unix.gettimeofday () +. 30. in
  while not (Hashtbl.mem browser.replies id) do
    read browser deadline
  done;
  let reply = Hashtbl.find browser.replies id in
  Hashtbl.remove browser.replies id;
  if member "error" reply <> `Null then failwith (method_ ^ ": " ^ json (member "error" reply));
  member "result" reply

let page browser method_ fields = call browser ~session:browser.session method_ fields

let evaluate browser ?session ?context_id expression =
  let result =
    call browser
      ~session:(Option.value ~default:browser.session session)
      "Runtime.evaluate"
      ([
         ("expression", `String expression);
         ("returnByValue", `Bool true);
         ("awaitPromise", `Bool true);
       ]
      @ match context_id with None -> [] | Some id -> [ ("contextId", `Int id) ])
  in
  if member "exceptionDetails" result <> `Null then failwith ("Browser evaluation: " ^ json result);
  result |> member "result" |> member "value"

let assert_js browser expression =
  if evaluate browser expression <> `Bool true then
    failwith ("Browser assertion failed: " ^ expression)

let start log =
  let root = "/ms-playwright/chromium_headless_shell-1255" in
  let folder =
    Sys.readdir root |> Array.to_list
    |> List.find (String.starts_with ~prefix:"chrome-headless-shell-linux")
  in
  let executable = root ^ "/" ^ folder ^ "/chrome-headless-shell" in
  let chrome_in, output = Unix.pipe ~cloexec:true () in
  let input, chrome_out = Unix.pipe ~cloexec:true () in
  let errors = Unix.openfile log [ Unix.O_CREAT; Unix.O_TRUNC; Unix.O_WRONLY ] 0o644 in
  let flags =
    [
      "--headless";
      "--hide-scrollbars";
      "--mute-audio";
      "--no-sandbox";
      "--disable-dev-shm-usage";
      "--disable-background-networking";
      "--disable-background-timer-throttling";
      "--disable-backgrounding-occluded-windows";
      "--disable-back-forward-cache";
      "--disable-breakpad";
      "--disable-component-extensions-with-background-pages";
      "--disable-component-update";
      "--disable-default-apps";
      "--disable-extensions";
      "--disable-hang-monitor";
      "--disable-ipc-flooding-protection";
      "--disable-popup-blocking";
      "--disable-prompt-on-repost";
      "--disable-renderer-backgrounding";
      "--allow-pre-commit-input";
      "--disable-features=AvoidUnnecessaryBeforeUnloadCheckSync,DestroyProfileOnBrowserClose,HttpsUpgrades,HttpsFirstBalancedModeAutoEnable,LensOverlay,MediaRouter,PaintHolding,ThirdPartyStoragePartitioning,AvoidCorsURLLoaderRestartOnRedirect,TcpPortRandomizationWin,OptimizationHints,NetworkTimeServiceQuerying,AimEnabled,PreconnectToSearch,msForceBrowserSignIn,msEdgeUpdateLaunchServicesPreferredVersion";
      "--enable-features=CDPScreenshotNewSurface,SkipListAccountsWithoutGaiaCookies";
      "--force-color-profile=srgb";
      "--metrics-recording-only";
      "--no-first-run";
      "--no-default-browser-check";
      "--password-store=basic";
      "--use-mock-keychain";
      "--no-service-autorun";
      "--disable-search-engine-choice-screen";
      "--unsafely-disable-devtools-self-xss-warnings";
      "--enable-unsafe-swiftshader";
      "--disable-stack-profiler";
      "--disable-infobars";
      "--disable-sync";
      "--do-not-de-elevate";
      "--blink-settings=primaryHoverType=2,availableHoverTypes=2,primaryPointerType=4,availablePointerTypes=4";
      "--user-data-dir=/tmp/dream-chromium-" ^ string_of_int (Unix.getpid ());
      "--remote-debugging-pipe";
      "--no-startup-window";
    ]
  in
  let argv =
    [ "sh"; "-c"; "exec \"$@\" 3<&0 4>&1 </dev/null >/dev/null"; "chromium"; executable ] @ flags
    |> Array.of_list
  in
  let pid = Unix.create_process "/bin/sh" argv chrome_in chrome_out errors in
  List.iter Unix.close [ chrome_in; chrome_out; errors ];
  {
    pid;
    input;
    output;
    buffer = "";
    serial = 0;
    replies = Hashtbl.create 32;
    session = "";
    context = "";
    loaded = false;
    frame_sessions = [];
    execution_contexts = [];
    log;
  }

let close_page browser =
  if browser.context <> "" then (
    ignore
      (call browser "Target.disposeBrowserContext"
         [ ("browserContextId", `String browser.context) ]);
    browser.context <- "")

let open_page browser ~width ~height ~javascript ~theme ~base =
  close_page browser;
  browser.context <-
    call browser "Target.createBrowserContext" [] |> member "browserContextId" |> string;
  let target =
    call browser "Target.createTarget"
      [ ("url", `String "about:blank"); ("browserContextId", `String browser.context) ]
    |> member "targetId"
  in
  browser.session <-
    call browser "Target.attachToTarget" [ ("targetId", target); ("flatten", `Bool true) ]
    |> member "sessionId" |> string;
  browser.frame_sessions <- [];
  browser.execution_contexts <- [];
  List.iter
    (fun method_ -> ignore (page browser method_ []))
    [ "Page.enable"; "Runtime.enable"; "Network.enable" ];
  ignore
    (page browser "Page.setFontFamilies"
       [
         ( "fontFamilies",
           object_
             (List.map
                (fun (name, value) -> (name, `String value))
                [
                  ("standard", "Times New Roman");
                  ("fixed", "Monospace");
                  ("serif", "Times New Roman");
                  ("sansSerif", "Arial");
                  ("cursive", "Comic Sans MS");
                  ("fantasy", "Impact");
                ]) );
       ]);
  ignore
    (page browser "Target.setAutoAttach"
       [
         ("autoAttach", `Bool true); ("waitForDebuggerOnStart", `Bool true); ("flatten", `Bool true);
       ]);
  ignore
    (page browser "Fetch.enable"
       [ ("patterns", `List [ object_ [ ("urlPattern", `String "https://stackblitz.com/*") ] ]) ]);
  ignore
    (page browser "Emulation.setDeviceMetricsOverride"
       [
         ("width", `Int width);
         ("height", `Int height);
         ("screenWidth", `Int width);
         ("screenHeight", `Int height);
         ("deviceScaleFactor", `Int 1);
         ("mobile", `Bool false);
       ]);
  ignore (page browser "Emulation.setScriptExecutionDisabled" [ ("value", `Bool (not javascript)) ]);
  ignore (page browser "Emulation.setLocaleOverride" [ ("locale", `String "en-GB") ]);
  ignore (page browser "Emulation.setTimezoneOverride" [ ("timezoneId", `String "UTC") ]);
  ignore
    (page browser "Emulation.setEmulatedMedia"
       [
         ( "features",
           `List
             (List.map
                (fun (name, value) -> object_ [ ("name", `String name); ("value", `String value) ])
                [ ("prefers-reduced-motion", "reduce"); ("prefers-color-scheme", "light") ]) );
       ]);
  ignore
    (page browser "Network.setCookie"
       [ ("name", `String "theme"); ("value", `String theme); ("url", `String base) ])

let wait browser predicate =
  let deadline = Unix.gettimeofday () +. 30. in
  let rec loop () =
    let rec drain () =
      let ready, _, _ = Unix.select [ browser.input ] [] [] 0. in
      if String.contains browser.buffer '\000' || ready <> [] then (
        read browser deadline;
        drain ())
    in
    drain ();
    if not (predicate ()) then (
      if Unix.gettimeofday () >= deadline then failwith "Timed out waiting for browser state";
      pause 0.03;
      loop ())
  in
  loop ()

let goto browser url =
  browser.loaded <- false;
  let result = page browser "Page.navigate" [ ("url", `String url) ] in
  if member "errorText" result <> `Null then failwith (json result);
  let deadline = Unix.gettimeofday () +. 30. in
  while not browser.loaded do
    read browser deadline
  done;
  ignore (evaluate browser "document.fonts.ready.then(() => true)")

let click browser selector =
  let point =
    evaluate browser
      ("(()=>{const e=document.querySelector("
      ^ json (`String selector)
      ^ ");if(!e)throw new Error('Missing click target');e.scrollIntoView({block:'center'});const \
         r=e.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2};})()")
  in
  List.iter
    (fun type_ ->
      ignore
        (page browser "Input.dispatchMouseEvent"
           [
             ("type", `String type_);
             ("x", member "x" point);
             ("y", member "y" point);
             ("button", `String "left");
             ("clickCount", `Int 1);
           ]))
    [ "mousePressed"; "mouseReleased" ]

let fill browser selector value =
  click browser selector;
  ignore
    (page browser "Input.dispatchKeyEvent"
       [
         ("type", `String "keyDown");
         ("key", `String "a");
         ("code", `String "KeyA");
         ("windowsVirtualKeyCode", `Int 65);
         ("modifiers", `Int 2);
       ]);
  ignore
    (page browser "Input.dispatchKeyEvent"
       [
         ("type", `String "keyUp");
         ("key", `String "a");
         ("code", `String "KeyA");
         ("windowsVirtualKeyCode", `Int 65);
         ("modifiers", `Int 2);
       ]);
  ignore (page browser "Input.insertText" [ ("text", `String value) ])

let screenshot browser ~full path =
  ignore
    (page browser "Input.dispatchMouseEvent"
       [ ("type", `String "mouseMoved"); ("x", `Int 0); ("y", `Int 0) ]);
  ignore (evaluate browser "document.fonts.ready.then(() => true)");
  pause 0.1;
  let clip =
    if full then
      let metrics = page browser "Page.getLayoutMetrics" [] in
      let size = member "cssContentSize" metrics in

      [
        ( "clip",
          object_
            [
              ("x", `Int 0);
              ("y", `Int 0);
              ("width", evaluate browser "window.innerWidth");
              ("height", member "height" size);
              ("scale", `Int 1);
            ] );
      ]
    else []
  in
  let result =
    page browser "Page.captureScreenshot"
      ([
         ("format", `String "png");
         ("fromSurface", `Bool true);
         ("captureBeyondViewport", `Bool full);
       ]
      @ clip)
  in
  let bytes = result |> member "data" |> string |> Base64.decode_exn in
  let output = open_out_bin path in
  output_string output bytes;
  close_out output

let stop browser =
  (try
     close_page browser;
     ignore (call browser "Browser.close" [])
   with _ -> ());
  Unix.close browser.output;
  Unix.close browser.input;
  ignore (Unix.waitpid [] browser.pid)
