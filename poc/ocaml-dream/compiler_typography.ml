(* Typography applies only to prose nodes, never fenced/inline code or URLs. *)
let smart text =
  let chars = Compiler_util.unicode_chars text |> Array.of_list in
  let length = Array.length chars and output = Buffer.create (String.length text) in
  let ascii index char =
    index >= 0 && index < Array.length chars && Uchar.to_int chars.(index) = Char.code char
  in
  let space index = index < 0 || index >= length || Compiler_util.unicode_space chars.(index) in
  let opening index = space (index - 1) || List.exists (ascii (index - 1)) [ '('; '['; '{'; '-' ] in
  let rec loop index =
    if index < length then
      if ascii index '.' && ascii (index + 1) '.' && ascii (index + 2) '.' then (
        Buffer.add_string output "…";
        loop (index + 3))
      else if
        ascii index '-'
        && ascii (index + 1) '-'
        && not (ascii (index - 1) '-' || ascii (index + 2) '-')
      then (
        Buffer.add_string output "—";
        loop (index + 2))
      else if ascii index '\'' || ascii index '"' then (
        let single = ascii index '\'' in
        let before_digit = index + 1 < length && Uucp.Gc.general_category chars.(index + 1) = `Nd in
        let start = opening index && (not (space (index + 1))) && not (single && before_digit) in
        Buffer.add_string output
          (if single then if start then "‘" else "’" else if start then "“" else "”");
        loop (index + 1))
      else (
        Uutf.Buffer.add_utf_8 output chars.(index);
        loop (index + 1))
  in
  loop 0;
  Buffer.contents output

let prose body =
  Soup.descendants body |> Soup.to_list |> List.filter Soup.is_text
  |> List.iter (fun node ->
      let ancestors = Soup.ancestors node |> Soup.to_list |> List.map Soup.name in
      if not (List.exists (fun tag -> List.mem tag ancestors) [ "code"; "pre"; "kbd"; "samp" ]) then (
        let text = Soup.leaf_text node |> Option.get in
        let linkify = not (List.mem "a" ancestors) in
        let expression = Str.regexp "https?://[^ \t\r\n<>]+" in
        let rec parts position =
          match
            if linkify then
              try Some (Str.search_forward expression text position) with Not_found -> None
            else None
          with
          | None ->
              if position < String.length text then
                Soup.insert_before node
                  (Soup.create_text
                     (smart (String.sub text position (String.length text - position))))
          | Some start ->
              let finish = Str.match_end () in
              let rec trim finish =
                if finish > start && List.mem text.[finish - 1] [ '.'; ','; ';'; ':'; '!'; '?' ]
                then trim (finish - 1)
                else if finish > start && text.[finish - 1] = ')' then
                  let url = String.sub text start (finish - start) in
                  let count char =
                    String.fold_left (fun n c -> n + if c = char then 1 else 0) 0 url
                  in
                  if count ')' > count '(' then trim (finish - 1) else finish
                else finish
              in
              let finish = trim finish in
              if start > position then
                Soup.insert_before node
                  (Soup.create_text (smart (String.sub text position (start - position))));
              let url = String.sub text start (finish - start) in
              let link = Soup.create_element ~attributes:[ ("href", url) ] "a" in
              Soup.append_child link (Soup.create_text url);
              Soup.insert_before node link;
              parts finish
        in
        parts 0;
        Soup.delete node))
