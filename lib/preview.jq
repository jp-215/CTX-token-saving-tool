# Preview for an over-limit `ctx get --preview`. Run with -r on the saved result.
# Arguments: $n (rows to show), $h (handle of the saved result).
# An array prints its row count, then its first $n items: as a table when they are all objects,
# else as minified JSON, one per line. Anything else prints one line that names its type.
def cell: if type == "object" or type == "array" then tojson else . end;
def rows:
  (reduce (.[] | keys_unsorted[]) as $k ([]; if index($k) then . else . + [$k] end)) as $cols
  | ($cols | @tsv), (.[] as $r | [$cols[] as $c | $r[$c] | cell] | @tsv);
if type == "array" then
  "\(length) rows, showing \([length, $n] | min). Full result saved as ctx handle \($h).",
  (.[:$n] | if length > 0 and all(.[]; type == "object") then rows else .[] | tojson end)
else "Result is one \(type), not rows. Full result saved as ctx handle \($h)."
end
