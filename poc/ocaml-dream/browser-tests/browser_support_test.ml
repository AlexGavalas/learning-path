let expect label value = if not value then failwith ("Browser tool regression: " ^ label)

let rejects callback =
  try
    callback ();
    false
  with Failure _ -> true

let () =
  let directory = Filename.temp_file "dream-browser" "" in
  Unix.unlink directory;
  Unix.mkdir directory 0o755;
  let image name channels values =
    let pixels = Bigarray.Array1.of_array Bigarray.int8_unsigned Bigarray.c_layout values in
    let path = directory ^ "/" ^ name ^ ".png" in
    Stb_image_write.png path ~w:1 ~h:1 ~c:channels pixels;
    path
  in
  let rgb = image "rgb" 3 [| 12; 34; 56 |] and rgba = image "rgba" 4 [| 12; 34; 56; 255 |] in
  let diff = directory ^ "/diff.png" in
  Screenshot.compare ~expected:rgb ~actual:rgba ~diff;
  let slight = image "slight" 3 [| 13; 35; 57 |] in
  Screenshot.compare ~expected:rgb ~actual:slight ~diff;
  let changed = image "changed" 4 [| 255; 255; 255; 255 |] in
  expect "changed colour rejected"
    (rejects (fun () -> Screenshot.compare ~expected:rgb ~actual:changed ~diff));
  expect "PNG diff written" (Sys.file_exists diff);
  Sys.readdir directory |> Array.iter (fun name -> Unix.unlink (directory ^ "/" ^ name));
  Unix.rmdir directory;
  print_endline
    "Native browser tools passed: RGB/RGBA decoding, colour threshold, changed-pixel rejection and \
     PNG diffs"
