# Domain docs

This repository uses a single-context layout. The root `GLOSSARY.md` defines
shared domain terms, and `docs/adr/` holds architecture decisions. Create these
files only when a term or decision needs to be recorded.

Before exploring a code area, read `GLOSSARY.md` if it exists and relevant ADRs
under `docs/adr/` if that directory exists. Proceed when either is absent.

Use glossary terms in issue titles, proposals, tests, and implementation notes.
If a needed concept is missing, reconsider the term or record the gap for
`domain-modeling`. Surface any conflict with an existing ADR before changing
the design.
