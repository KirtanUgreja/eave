# Contributing to Eave

Thank you for helping. You do not need to write code: a clear bug report helps just as much.

| You want to | Do this |
|---|---|
| Report a bug | Fill in the [bug form](https://github.com/KirtanUgreja/eave/issues/new?template=bug.yml) |
| Suggest something | Fill in the [idea form](https://github.com/KirtanUgreja/eave/issues/new?template=idea.yml) |
| Fix a typo or unclear text | Send a pull request straight away |
| Fix a bug | Comment on its issue first, so that two people do not fix the same one |
| Add something new | Open an idea first, and wait for a yes before you write the code |
| Report a security problem | Follow [SECURITY.md](SECURITY.md), not a public issue |

New here? Look for issues labelled [good first issue](https://github.com/KirtanUgreja/eave/labels/good%20first%20issue). If there are none, a bug you have met yourself is a good place to start.

## What fits

Eave turns the edges of the trackpad into controls, and stays small. A new feature fits if it:

- works from an edge or a corner of the trackpad
- is clear without a manual
- keeps Eave off the internet, and needs no new permission
- costs nothing while your fingers are off the edges
- is not something a shortcut on a corner already does well

Good ideas are sometimes turned down because they do not fit this list. The licence lets you build them in a copy of your own.

## Set up

You need an Apple silicon Mac with macOS 15 or later, because Blood does not run on Intel Macs (what it builds does), the Xcode Command Line Tools and [Blood](https://blood-lang.org) 0.0.28. Newer versions of Blood may need changes to the code.

[Fork Eave](https://github.com/KirtanUgreja/eave/fork), then run this with your GitHub name in place of `YOUR-NAME`:

```sh
git clone https://github.com/YOUR-NAME/eave.git
cd eave
git config core.hooksPath .githooks
./test.sh
./bundle.sh
open dist/Eave.app
```

The third line turns on a check that every commit raises the version.

Quit any other copy of Eave first, or both will react to the same slide. macOS asks for Accessibility again after each build of your own; [Good to know](docs/how-it-works.md#good-to-know) says why.

[How it works](docs/how-it-works.md) says what each file holds. `blood guide` explains the language.

## Send a change

1. Keep it to one change, on a branch of its own.
2. Add a test for it. `gesture.blood` and `corner.blood` are the easiest to test.
3. Raise the version: `./version.sh patch` for a fix, `./version.sh minor` for something new. If another change took that number first, raise it again.
4. Run `./test.sh`.
5. Try it with a real finger on a real trackpad. The tests only simulate one.
6. If a screen changed, add a picture. `EG_SHOTS=/some/folder ./test.sh` saves every screen there.
7. Open the pull request, and say in your own words what changed and why.

Words in the app are short and plain, and every control has its name in words.

You may use AI tools. Read, understand and test what they write, because you answer for it.

One person reviews everything in their spare time, so an answer can take a while. If you hear nothing for two weeks, add a comment.

By sending a change, you agree to share it under the [MIT licence](LICENSE). Everyone here follows the [code of conduct](CODE_OF_CONDUCT.md).
