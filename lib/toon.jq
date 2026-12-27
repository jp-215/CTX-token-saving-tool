# TOON output for `ctx get --toon`: Token-Oriented Object Notation, spec version 4.4
# (https://github.com/toon-format/spec). Run with -r -s on the minified result of the user's filter.
# One value is encoded as it is, and a stream of several values as an array of them.
# Arguments: $d, the document delimiter ("," or "|" or a tab), and $indent, spaces per level.
# The output is one line per string, so jq ends it with a newline, which the spec leaves off.
# Numbers are written from their own digits and never rounded: 9007199254740993 and long
# decimals come out exact, in the canonical form of spec section 2.

def isprim: type != "object" and type != "array";
def pad($n): [range($n * $indent) | " "] | join("");
def zeros($n): [range($n) | "0"] | join("");
def dm: if $d == "," then "" else $d end;

# Section 2: no exponent between 1e-6 and 1e21, no trailing zeros, -0 becomes 0.
def num:
  tojson
  | capture("\\A(?<s>-?)(?<i>[0-9]+)(\\.(?<f>[0-9]+))?([eE](?<e>[+-]?[0-9]+))?\\z")
  | ((.i + (.f // "")) | sub("\\A0+"; "")) as $lead
  | ((.i | length) + ((.e // "0") | tonumber) - ((.i + (.f // "") | length) - ($lead | length))) as $p
  | ($lead | sub("0+\\z"; "")) as $g
  | ($g | length) as $n
  | if $n == 0 then "0"
    else .s +
      (if $p > 21 or $p < -5 then
         $g[0:1] + (if $n > 1 then "." + $g[1:] else "" end) + "e" + (if $p >= 1 then "+" else "" end) + ($p - 1 | tostring)
       elif $p <= 0 then "0." + zeros(-$p) + $g
       elif $p >= $n then $g + zeros($p - $n)
       else $g[0:$p] + "." + $g[$p:] end)
    end;

# Section 7.1: the only escapes are \\ \" \n \r \t and \u00xx for the other controls.
def hex2: "0123456789abcdef" as $h | $h[(. / 16 | floor):(. / 16 | floor) + 1] + $h[(. % 16):(. % 16) + 1];
def quoted:
  "\"" + (explode | map(
    if . == 92 then "\\\\" elif . == 34 then "\\\"" elif . == 10 then "\\n" elif . == 13 then "\\r"
    elif . == 9 then "\\t" elif . < 32 then "\\u00" + hex2 else [.] | implode end) | join("")) + "\"";

# Section 7.2: when a string value must be quoted.
def str($root):
  if . == "" or . == "true" or . == "false" or . == "null"
     or test("\\A[ \\t]|[ \\t]\\z|[:\"\\\\\\[\\]{}]|\\A[-#]|[\u0001-\u001f]")
     or test("\\A[+-]?[0-9]+(\\.[0-9]+)?(e[+-]?[0-9]+)?\\z"; "i")
     or (index($d) != null) or (index("\u0000") != null)
     or ($root and startswith("\ufeff"))
  then quoted else . end;

def prim: if type == "string" then str(false) elif type == "number" then num else tojson end;

# Section 7.3: keys, entry keys and field names.
def key: if test("\\A[A-Za-z_][A-Za-z0-9_.]*\\z") then . else quoted end;

# Section 9.3: the field list of a table, or null when the values do not make one.
# Input: an array of values. They must all be non-empty objects with the same keys, and each
# column must hold only primitives or, in turn, uniform objects (a nested field group).
def flist:
  if length == 0 or any(.[]; type != "object" or length == 0) then null
  else . as $rows
    | (.[0] | keys) as $sorted
    | if any(.[]; keys != $sorted) then null
      else [ (.[0] | keys_unsorted[]) as $k
             | [$rows[] | .[$k]]
             | if all(.[]; isprim) then {k: $k}
               else flist as $sub | if $sub == null then null else {k: $k, sub: $sub} end end ]
        | if any(.[]; . == null) then null else . end
      end
  end;
def fields: map((.k | key) + (if .sub then "{" + (.sub | fields) + "}" else "" end)) | join($d);
def cells($fl): . as $o | $fl[] | . as $f | $o[$f.k] | if $f.sub then cells($f.sub) else prim end;
def row($fl): [cells($fl)] | join($d);

# value($k; $n): a value in object-field position under the encoded key $k at depth $n.
# The root array and the root keyed table are the same with an empty key.
def value($k; $n):
  def item($n):
    if isprim then pad($n) + "- " + prim
    elif type == "array" then
      if all(.[]; isprim) then pad($n) + "- [\(length)\(dm)]:" + (if length > 0 then " " + (map(prim) | join($d)) else "" end)
      # Section 9.4: a nested array of anything else is a list. A table needs a key here.
      else pad($n) + "- [\(length)\(dm)]:", (.[] | item($n + 1)) end
    elif length == 0 then pad($n) + "-"
    # Section 10: the first field stands on the hyphen line, one level deeper for its scope.
    else to_entries as $es
      | ([$es[0] | .key as $k | .value | value($k | key; $n + 1)]
         | .[0] |= (pad($n) + "- " + .[(($n + 1) * $indent):]) | .[]),
        ($es[1:][] | .key as $k | .value | value($k | key; $n + 1))
    end;
  if isprim then pad($n) + $k + ": " + prim
  elif type == "array" then
    if length == 0 then pad($n) + $k + (if $k == "" then "[]" else ": []" end)
    elif all(.[]; isprim) then pad($n) + $k + "[\(length)\(dm)]: " + (map(prim) | join($d))
    else flist as $fl
      | if $fl != null then pad($n) + $k + "[\(length)\(dm)]{\($fl | fields)}:", (.[] | pad($n + 1) + row($fl))
        else pad($n) + $k + "[\(length)\(dm)]:", (.[] | item($n + 1)) end
    end
  elif length == 0 then pad($n) + $k + ":"
  else (if length >= 2 then [.[]] | flist else null end) as $fl
    # Section 9.5: an object of uniform objects is a table whose rows carry their keys.
    | if $fl != null then
        pad($n) + $k + "[\(length):\(dm)]{\($fl | fields)}:",
        (to_entries[] | pad($n + 1) + (.key | key) + ": " + (.value | row($fl)))
      else pad($n) + $k + ":", (to_entries[] | .key as $c | .value | value($c | key; $n + 1)) end
  end;

if length == 0 then empty elif length == 1 then .[0] else . end
| if isprim then (if type == "string" then str(true) else prim end)
elif type == "object" and length == 0 then empty
elif type == "object" and (length < 2 or ([.[]] | flist) == null) then to_entries[] | .key as $k | .value | value($k | key; 0)
else value(""; 0) end
