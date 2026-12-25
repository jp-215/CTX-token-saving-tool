# Prints an array of objects as a header line plus one tab-separated row per item.
def cell: if type == "object" or type == "array" then tojson else . end;
if type == "array" and length > 0 and all(.[]; type == "object") then
  (reduce (.[] | keys_unsorted[]) as $k ([]; if index($k) then . else . + [$k] end)) as $cols
  | ($cols | @tsv), (.[] as $r | [$cols[] as $c | $r[$c] | cell] | @tsv)
else tojson end
