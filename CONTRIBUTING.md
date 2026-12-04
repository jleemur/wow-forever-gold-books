# Contributing

## Releases

Releases are automatic. Every merge to `main` checks the PR titles merged since the last release, picks the next version from them, and publishes it: it updates `## Version` in `GoldBooks.toc` and `CHANGELOG.md`, makes a GitHub release with the zip, and uploads to CurseForge. Never change the version or the changelog by hand.

### Picking the version with the PR title

Versions are `MAJOR.MINOR.PATCH`, like `1.2.0`. Start the PR title with a type and a colon. The type decides which number goes up. The text after the colon becomes the changelog line, so write it the way players should read it.

| PR title | Version change | Use it for |
|---|---|---|
| `fix: Tooltips show the right day` | 1.2.0 → **1.2.1** (patch) | Fixing something that was broken |
| `perf: The ledger opens faster` | 1.2.0 → **1.2.1** (patch) | Making something faster |
| `feat: Net Worth shows gold through the day` | 1.2.0 → **1.3.0** (minor) | Something new players can use |
| `feat!: Settings start over in the new layout` | 1.2.0 → **2.0.0** (major) | A change that breaks or resets what players had |

Add `!` before the colon (`feat!:`, `fix!:`, `refactor!:`) to make any change a major release.

When a minor or major release goes out, the numbers after it reset to 0: 1.2.3 becomes 1.3.0 or 2.0.0.

These types don't release anything on their own, and don't show in the changelog:

| Type | Use it for |
|---|---|
| `docs:` | Docs, the README or CurseForge text |
| `chore:` | Housekeeping, like updating the game version |
| `ci:` | The GitHub workflows and release script |
| `refactor:` | Code changes players won't notice |
| `test:`, `style:`, `build:` | Tests, formatting, packaging |

They're included in the next release that a `fix:`, `perf:` or `feat:` PR triggers.

### When several PRs are merged before a release

Each merge to `main` releases right away. If a merge doesn't trigger a release (for example a `docs:` PR), the next `fix:` or `feat:` merge picks up everything since the last release. The biggest change wins: one `feat:` and three `fix:` PRs together make a minor release, and the changelog lists all of them.

### Checking before you merge

A check on each PR fails if the title doesn't start with one of the types above. To preview the next release from your local `main`:

```sh
DRY_RUN=1 bash .github/release.sh
```

### When WoW Forever updates

Update `## Interface` in `GoldBooks/GoldBooks.toc` in a PR titled like `fix: Works with WoW Forever 1.61.0`. The number spells out the game version: `16001` is 1.60.1 and `16100` is 1.61.0. Merging it releases a patch version, and the CurseForge upload is tagged with the new game version automatically.
