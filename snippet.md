## Large JSON: ctx handles

Large JSON is kept on disk and you get a handle in its place. Read it with `ctx get <handle> '<jq filter>'`, and select rows, pick fields or aggregate inside the filter, because anything you print stays in your context. Pipe commands that may print large JSON through `ctx auto`. `ctx help` lists the other commands.
