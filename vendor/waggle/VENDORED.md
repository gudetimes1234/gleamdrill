# Vendored waggle

waggle 0.3.0 from ~/github/_gleam/waggle, branch v0.3, commit 5b1cb51 (the author's own library;
unchanged here). Copied with

    git -C ~/github/_gleam/waggle archive 5b1cb51 gleam.toml LICENSE README.md CHANGELOG.md src \
      | tar -x -C vendor/waggle

Vendored because 0.3.0 isn't on hex yet and a path outside the repo resolves differently in each
git worktree.

Once waggle 0.3.0 is published, delete this folder and set `waggle = ">= 0.3.0 and < 0.4.0"` in
coachd/gleam.toml.
