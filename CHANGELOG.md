# Changelog

## Unreleased

- Name the function around each hunk after its line numbers, as `git diff` does: `-p` or `-F PATTERN` for `porrima diff`, and `heading:` for `unified` and `Diff#to_unified`.
- Place changes next to a form feed or vertical tab where `git diff` does. Git counts such a line as text, not as a blank one.

## 0.3.2 — 2026-12-28

- Report a conflict when the two sides change lines next to each other, as Git does. Such merges came out clean, even
  when one side added a line after text that the other side had replaced or removed
- Place changes where `git diff` does. An added method no longer starts with the `end` of the one before it, and merges
  agree with `git merge-file` in more cases
- Compare changed files up to five times as fast, and texts with large moved blocks in milliseconds instead of seconds

## 0.3.1 — 2026-12-24

- Add `ignore_whitespace:` to `diff`, `edits`, `hunks`, and `unified`, and `-w`, `-b`, and `--ignore-space-at-eol` to `porrima diff`, with the semantics of `git diff`.
- Parse Git extended patch headers: renames, copies, mode changes, empty files, binary markers, and quoted names. `Patch::FileDiff` gains `kind`, `old_mode`, `new_mode`, and `binary`.
- Apply Git renames, copies, and mode changes from `porrima apply`, and read `-` as standard input in every command.
- Accept stripped blank context lines and localized end-of-file markers in patches.
- Reject a creation patch when the file has content and a deletion patch that would leave content, instead of losing data.
- Fix `porrima apply` for paths below a directory named `a` or `b`, and for several sections that patch the same file.
- Fix CLI failures when paths and content both contain non-ASCII text, and in JSON output.
- Fix merges that joined two lines when one side dropped the final newline and the other appended text.
- Fix merges that removed two of several equal lines when both sides removed one.
- Refine inline differences in text with invalid byte sequences instead of raising.
- Compare interned lines during the Myers search, and apply every hunk of a file in one pass.

## 0.3.0 — 2026-09-24

- Add sparse cell and ordered slide difference APIs without application dependencies.

## 0.2.1 — 2026-09-21

- Add a deterministic side-by-side diff demo image and regeneration task.

## 0.2.0 — 2026-09-15

- Add zero-based merge output regions for conflict marker blocks.
- Add immutable single and bulk conflict resolution with custom replacement text.
- Add word-level inline refinement for conflict alternatives.

## 0.1.0 — 2026-09-12

- Initial release.
