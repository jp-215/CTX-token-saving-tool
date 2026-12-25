# Table output for `ctx get --table`. Run with -r -s on the minified result of the user's filter.
# An array of objects, or a stream of two or more objects, prints as a header line plus one
# tab-separated row per item. Anything else prints as minified JSON, one value per line.
def cell: if type == "object" or type == "array" then tojson else . end;
def rows:
  (reduce (.[] | keys_unsorted[]) as $k ([]; if index($k) then . else . + [$k] end)) as $cols
  | ($cols | @tsv), (.[] as $r | [$cols[] as $c | $r[$c] | cell] | @tsv);
def table: type == "array" and length > 0 and all(.[]; type == "object");
if length == 1 then .[0] | if table then rows else tojson end
elif length > 1 and table then rows
else .[] | tojson end
