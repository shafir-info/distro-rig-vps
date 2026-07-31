<!-- Security problems do not belong in a pull request either. See SECURITY.md. -->

## What and why

<!-- What changes, and what problem it solves. Link an issue if there is one. -->

## What you ran

<!--
The offline gate is the canonical check and needs no KVM. Run it from a clean tree -- an
untracked file in your working directory changes the count and gives a result the commit
cannot reproduce.
-->

```
bash tests/release-gate.sh
```

<!-- Paste the final PASS/FAIL line. If you ran a live tier, say which and on what host. -->

## Checklist

<!--
For a documentation-only change, mark inapplicable items N/A and say what you did check --
links, rendering, or regenerated media. The gate still applies to documentation that changes
commands, verification claims, security boundaries, or generated media.
-->

- [ ] The offline gate passes on a clean tree.
- [ ] shellcheck passes with only the documented per-file suppressions; files that are ASCII-only today stay ASCII-only.
- [ ] I restarted or reinstalled each affected installed component and `dr-vps version` or `rigctl version` reports the build I tested — or this PR changes no installed component.
- [ ] New behaviour has a regression test that fails without the change, or this PR changes no behaviour.
- [ ] Documentation reconciles to the code, not the reverse.
- [ ] I did not promote a `STATUS.md` row to LIVE without a run to back it.
- [ ] Any security claim states its boundary in the same sentence.

## Anything deliberately left out

<!--
A known gap stated here is fine. A silent one is not. If this change is partial, say what it
does not cover and why.
-->
