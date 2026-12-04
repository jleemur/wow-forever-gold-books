# Gold Books

WoW Forever addon (Mainline UI, interface 16001): a net worth tracker plus an auction house ledger. The addon is the `GoldBooks/` folder.

## Rules

- Keep it simple. Use Blizzard's own APIs, templates and patterns over custom code, and nothing hacky.
- Stay standalone: no libraries beyond the ones in `GoldBooks/Libs`.
- Verify every API against `.reference/` (this client's Blizzard UI source and API dumps, git-ignored). It's a sparse git checkout: use `git -C .reference/wow-ui-source ls-tree -r --name-only HEAD` and `git show HEAD:<path>`, or the Grep tool. Never `git grep`; it hangs.
- Keep comments short and concise: one line where possible, and don't restate the code.
- Text players see should be plain English, with no jargon.
- When the saved data's shape changes, bump `DATA_VERSION` in `GoldBooks.lua` and add a migration step.
- Syntax-check with LuaJIT: `luajit -bl <file> > /dev/null`.

## Git

- Work on a branch and open a PR to `main` on GitHub (jleemur/wow-forever-gold-books). Use `gh` at `C:\Program Files\GitHub CLI\gh.exe` (it may not be on PATH).
- For new fixes and features, run `/simplify` then `/code-review` before opening the PR.
- No `Co-Authored-By` or other Claude attribution in commits or PRs.
- PR titles follow Conventional Commits, because squash merges make the title the commit on `main` that sets the next version: `feat: ...` (new version 1.x.0), `fix: ...` or `perf: ...` (1.1.x), `feat!: ...` (2.0.0), and `docs:`, `chore:`, `ci:`, `refactor:` or `test:` for no release. Write the part after the colon as a plain-English changelog line. `CONTRIBUTING.md` explains it for people.

## Release

Automatic: each push to `main` runs `.github/workflows/release.yml`, which runs `.github/release.sh`. When the commits since the last `v*` tag call for a release, it bumps `## Version` in `GoldBooks.toc`, adds the notes to `CHANGELOG.md`, commits and tags, makes a GitHub release with the zip, and uploads to CurseForge. Don't bump the version or edit `CHANGELOG.md` by hand. `DRY_RUN=1 bash .github/release.sh` previews the next release.

CurseForge needs the `CURSEFORGE_TOKEN` secret and the `CURSEFORGE_PROJECT_ID` and `CURSEFORGE_GAME_VERSION` (the game version's name on CurseForge, e.g. `1.60.1`) variables in the repo's Actions settings. When WoW Forever updates, change `CURSEFORGE_GAME_VERSION` (and `## Interface` in the toc). Without them the upload is skipped with a warning.
