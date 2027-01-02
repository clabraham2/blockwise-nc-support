# Contributing

## Commit messages

Every commit message and every pull request title follows [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):

```
type(scope)!: description

body

footers
```

- **Type**: `feat` for something new, `fix` for a bug fix, or one of `build`, `chore`, `ci`, `docs`, `perf`, `refactor`, `revert`, `style` and `test`.
- **Scope**: optional, the part of the repository that changes, such as `fix(mdes): …`.
- **Body and footers**: optional, each after a blank line.
- **Breaking change**: a `!` before the colon, a `BREAKING CHANGE: description` footer, or both.

For example:

```
fix: keep the attachment point of a setup without fixture bodies
```

### The check

A workflow on GitHub checks the title and each commit of a pull request, and each commit pushed to `main`.

To have Git check a message before it commits, run this once in your clone:

```
git config core.hooksPath .githooks
```

The workflow rejects two kinds of message that the hook does not stop:

- `git revert` and GitHub's **Revert** button write `Revert "fix: …"`. Change it to `revert: …`, in the commit and in the title.
- `git commit --fixup` and `--squash` write `fixup! …` and `squash! …`. Fold these commits in with `git rebase -i --autosquash` before you ask for a merge.
