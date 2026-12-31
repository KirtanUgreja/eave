# Security

Eave has Accessibility permission, which lets it press keys for you. So security problems matter here.

## Report a problem

**Please do not open a public issue.** Use the [private form](https://github.com/KirtanUgreja/eave/security/advisories/new). Only you and the maintainer can see it.

Include:

1. what someone could do with the problem
2. the steps to make it happen
3. your version of Eave and of macOS

One person looks after Eave in their spare time, so a reply can take some days. When the fix is out, you are credited, unless you would rather not be.

## Which versions get fixes

Only the [latest release](https://github.com/KirtanUgreja/eave/releases/latest).

## What counts

| Please report | Not a problem in Eave |
|---|---|
| Another program can use Eave's Accessibility permission | A Mac that already runs malware as you |
| Eave itself goes online | A shortcut you added goes online: it runs in Apple's app |
| The update helper reads or sends something about you | GitHub sees your IP address when the helper looks for updates, as any website does |
| `install.sh` or an update accepts an app this project did not sign | macOS warns about a zip downloaded in a browser: Apple has not checked Eave |

[Safety](docs/how-it-works.md#safety) says how Eave protects itself.
