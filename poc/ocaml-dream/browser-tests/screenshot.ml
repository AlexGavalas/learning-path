let load path =
  match Stb_image.load path with
  | Ok image -> image
  | Error (`Msg error) -> failwith (path ^ ": " ^ error)

let channel (image : Stb_image.int8 Stb_image.t) pixel component =
  let position =
    image.offset + (pixel / image.width * image.stride) + (pixel mod image.width * image.channels)
  in
  if component = 3 then
    if image.channels = 2 then image.data.{position + 1}
    else if image.channels = 4 then image.data.{position + 3}
    else 255
  else image.data.{position + if image.channels < 3 then 0 else component}

(* The existing screenshots use a 0.1 YIQ colour threshold and zero permitted
   changed pixels. Keep that threshold; do not broaden it or update baselines. *)
let colour_delta left right pixel =
  let blended image component =
    let alpha = float (channel image pixel 3) /. 255. in
    255. +. ((float (channel image pixel component) -. 255.) *. alpha)
  in
  let r = blended left 0 -. blended right 0
  and g = blended left 1 -. blended right 1
  and b = blended left 2 -. blended right 2 in
  let y = (r *. 0.29889531) +. (g *. 0.58662247) +. (b *. 0.11448223) in
  let i = (r *. 0.59597799) -. (g *. 0.27417610) -. (b *. 0.32180189) in
  let q = (r *. 0.21147017) -. (g *. 0.52261711) +. (b *. 0.31114694) in
  (0.5053 *. y *. y) +. (0.299 *. i *. i) +. (0.1957 *. q *. q)

let compare ~expected ~actual ~diff =
  let left = load expected and right = load actual in
  if left.width <> right.width || left.height <> right.height then
    failwith
      (Printf.sprintf "Screenshot dimensions differ: expected %dx%d, actual %dx%d (%s)" left.width
         left.height right.width right.height actual);
  let width = left.width and height = left.height in
  let differences =
    Bigarray.Array1.create Bigarray.int8_unsigned Bigarray.c_layout (width * height * 4)
  in
  let count = ref 0 in
  for pixel = 0 to (width * height) - 1 do
    let index = pixel * 4 in
    let changed = colour_delta left right pixel > 35215. *. 0.1 *. 0.1 in
    if changed then incr count;
    for component = 0 to 3 do
      differences.{index + component} <-
        (if component = 3 then 255
         else if changed then if component = 0 then 255 else 0
         else 220 + (channel left pixel component / 8))
    done
  done;
  if !count > 0 then (
    Stb_image_write.png diff ~w:width ~h:height ~c:4 differences;
    failwith (Printf.sprintf "%d pixels differ: %s (diff %s)" !count actual diff))
