This is a Blood package (`package.blood` + `.blood` files).
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Run `blood check` and `blood test` after edits (both auto-sync disk).

## Every change raises the version

However small the change, code or not, raise the version as part of it, before committing:

- `./version.sh patch` for a fix or a small change
- `./version.sh minor` for something new
- `./version.sh major` when people's settings or setups stop working

`./test.sh` fails and the commit hook refuses the commit if this was forgotten. In a new clone, turn the hook on with `git config core.hooksPath .githooks`.

Eave compares its version with the tag of the latest GitHub release, and offers an update when that one is newer. So a release's tag is always `v` and the version it was built from, such as `v0.4.0`.
