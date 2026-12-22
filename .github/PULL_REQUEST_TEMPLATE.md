<!-- Thanks for the pull request. CONTRIBUTING.md has the details behind each
     line below; delete what does not apply. -->

## What this changes, and why

<!-- The problem or the gap, then the change. Link the issue if there is one
     (Fixes #N). If you considered another way and rejected it, say why. -->

## How it was checked

- [ ] `script/gate` passes (the pre-commit hook runs it; CI runs it as "Gate")
- [ ] `script/ci-local` passes (the pre-push hook runs it), or the failures are
      explained below. Its last line, which says what ran and what is left to CI:
- [ ] A change to the framework's structure (code moved between methods, classes or
      files, a new abstraction, different generator output) was run compiled under
      Spinel, not only under CRuby; the tests run are named below
- [ ] New or changed behaviour has a test under `test/`; changed snapshots
      (`test/*.rb.expected`) are explained below
- [ ] Documentation that describes the changed behaviour is updated (README,
      `docs/`, the YARD comments behind the API reference, `site/` and its
      four translations)

## Notes for the reviewer

<!-- Anything you are unsure about, a Spinel constraint you ran into, a
     follow-up you left out on purpose. -->
