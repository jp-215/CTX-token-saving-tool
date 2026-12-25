# shape.jq plus value hints: fields with at most 6 distinct short values list them; other numbers show a range.
# Arguments: $depth (max nesting), $sample (array items read per array).
# A string longer than 24 characters, or one with a control character, ends the hints for its path.
def seg: if test("^[A-Za-z_][A-Za-z0-9_]*$") then "." + . else ".[" + tojson + "]" end;
def hint: if type == "string" then (if length <= 24 and all(explode[]; . >= 32) then [.] else "long" end)
          elif type == "number" or type == "boolean" then [.] else null end;
def walkp($p; $parent; $d):
  [$p, $parent, type, (if type == "array" then length else null end),
   ($d >= $depth and (type == "object" or type == "array") and length > 0), hint],
  (if $d >= $depth then empty
   elif type == "object" then to_entries[] | .key as $k | .value | walkp($p + ($k | seg); $p; $d + 1)
   elif type == "array" then .[:$sample][] | walkp($p + "[]"; null; $d + 1)
   else empty end);
reduce walkp(""; null; 0) as [$p, $parent, $t, $n, $cut, $h] ({};
  .[$p] |= ((. // {parent: $parent, types: {}, count: 0, lo: null, hi: null, cut: false, vals: {}, over: false, min: null, max: null})
            | .types[$t] += 1
            | .count += 1
            | .cut = (.cut or $cut)
            | (if $n == null then . else .lo = ([.lo // $n, $n] | min) | .hi = ([.hi // $n, $n] | max) end)
            | (if $h == "long" then .over = true | .vals = {}
               elif $h == null or .over then .
               else .vals[$h[0] | if . == "" then "\"\"" else tostring end] = true
                    | (if (.vals | length) > 6 then .over = true | .vals = {} else . end) end)
            | (if $t == "number" then .min = ([.min // $h[0], $h[0]] | min) | .max = ([.max // $h[0], $h[0]] | max) else . end)))
| . as $all
| (to_entries[]
   | .key as $p | .value as $v
   | [ (if $p == "" then "." elif $p[0:1] == "[" then "." + $p else $p end),
       ($v.types | keys | join("|")),
       ([ (if $v.hi == null then empty elif $v.lo == $v.hi then "x\($v.hi)" else "x\($v.lo)..\($v.hi)" end),
          (if $v.parent != null and $v.count < ($all[$v.parent].types.object // 0)
           then "in \($v.count) of \($all[$v.parent].types.object)" else empty end),
          (if ($v.vals | length) > 0
           then ($v.vals | keys_unsorted | (if all(.[]; test("^-?[0-9]+(\\.[0-9]+)?$")) then sort_by(tonumber) else . end) | join("|"))
           elif $v.min != null then "\($v.min)..\($v.max)" else empty end),
          (if $v.cut then "..." else empty end) ] | join("  ")) ]
   | join("\t")),
  (if any($all[]; (.hi // 0) > $sample)
   then "note: arrays longer than \($sample) items were sampled (first \($sample)); pass --all to read every item"
   else empty end)
