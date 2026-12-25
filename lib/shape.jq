# Lists every distinct path with its types, array sizes and how often optional keys appear.
# Arguments: $depth (max nesting), $sample (array items read per array).
def seg: if test("^[A-Za-z_][A-Za-z0-9_]*$") then "." + . else ".[" + tojson + "]" end;
def walkp($p; $parent; $d):
  [$p, $parent, type, (if type == "array" then length else null end),
   ($d >= $depth and (type == "object" or type == "array") and length > 0)],
  (if $d >= $depth then empty
   elif type == "object" then to_entries[] | .key as $k | .value | walkp($p + ($k | seg); $p; $d + 1)
   elif type == "array" then .[:$sample][] | walkp($p + "[]"; null; $d + 1)
   else empty end);
reduce walkp(""; null; 0) as [$p, $parent, $t, $n, $cut] ({};
  .[$p] |= ((. // {parent: $parent, types: {}, count: 0, lo: null, hi: null, cut: false})
            | .types[$t] += 1
            | .count += 1
            | .cut = (.cut or $cut)
            | if $n == null then . else .lo = ([.lo // $n, $n] | min) | .hi = ([.hi // $n, $n] | max) end))
| . as $all
| (to_entries[]
   | .key as $p | .value as $v
   | [ (if $p == "" then "." elif $p[0:1] == "[" then "." + $p else $p end),
       ($v.types | keys | join("|")),
       ([ (if $v.hi == null then empty elif $v.lo == $v.hi then "x\($v.hi)" else "x\($v.lo)..\($v.hi)" end),
          (if $v.parent != null and $v.count < ($all[$v.parent].types.object // 0)
           then "in \($v.count) of \($all[$v.parent].types.object)" else empty end),
          (if $v.cut then "..." else empty end) ] | join("  ")) ]
   | join("\t")),
  (if any($all[]; (.hi // 0) > $sample)
   then "note: arrays longer than \($sample) items were sampled (first \($sample)); pass --all to read every item"
   else empty end)
