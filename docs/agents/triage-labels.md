# Triage labels

The Matt Pocock `triage` skill applies to playground-only Markdown issues in
`.scratch/`. Its five canonical state roles use their default strings:

| Role | Local label | Meaning |
| --- | --- | --- |
| `needs-triage` | `needs-triage` | Maintainer evaluation needed |
| `needs-info` | `needs-info` | Waiting for reporter information |
| `ready-for-agent` | `ready-for-agent` | Specified enough for an agent |
| `ready-for-human` | `ready-for-human` | Needs human implementation |
| `wontfix` | `wontfix` | Will not be actioned |

Use one state role per local issue. The `triage` skill also uses the category
roles `bug` and `enhancement`.

For public module issues, use the project's actual Drupal.org status or GitLab
work-item labels instead. Classic Drupal.org statuses include Active, Needs
work, Needs review, Reviewed & tested by the community (RTBC), Fixed, and
closed outcomes. Migrated projects may use `state::needsWork`,
`state::needsReview`, and `state::rtbc`; verify the project's labels. Also
inspect the MR's Draft/Ready state, approvals, and CI pipeline. These are
public workflow signals, not aliases for the five local triage roles.
