# Git workflow

- Default branch is `master`. Branch from an up-to-date `master`; name it `<ticket>-short-slug` or `short-slug`.
- Small commits, imperative messages ("Add item search endpoint"). One topic per pull request.
- Before opening a PR: backend tests and lint pass, `bun run lint` passes, the client is regenerated if the API
  changed, and `/review-diff` has no blocking findings.
- Push only your feature branch (`git push -u origin <branch>`), then open a PR to `master`. A teammate reviews and
  merges; Claude never merges and never pushes to `master`.
- Never force-push, `git reset --hard`, or `git clean -f`: the safety hooks block them. If history must be
  rewritten, the developer does it by hand.
- `release-notes.md` is updated by the release workflow; do not edit it in feature PRs.
