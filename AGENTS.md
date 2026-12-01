# What this repository is

An MTG GPU rules engine and learner, intended to be public. It is an
experiment in LLM-driven coding that is being cleaned up; favour small,
readable, reviewed changes.

# Adding code

1. Run `tools/content_gate.py --root <candidate directory>` on new material
   before adding it, and fix what it reports at the source (configuration
   instead of machine names, `mtgai.paths` instead of absolute paths).
2. Add tests with the code. Tests that need unpublished recordings read them
   from the data root and skip when it is absent; prefer small synthetic
   fixtures.
3. Review the change with the user before committing.

Do not add allowances to `content-gate-allow.txt` without the user's agreement;
each needs a stated reason.

# Never commit

Credentials; names, emails, hostnames, addresses or home-directory paths;
game client files, protocol captures or account identifiers; card art or
flavor text; checkpoints, compiled kernels, archives or other binaries;
scratch folders or evidence bundles. Card names and rules text are fine.

# Results and records

Report results in your reply and in commit messages. Do not create evidence
bundles or report folders. Delete scratch outputs when a check is done.

# Style

Follow `ruff.toml` and `.clang-format`: one statement per line, four-space
indentation. Run `ruff check` and `ruff format` on files you change.
