# Schema.org Blueprints issue dashboard

Initial queue snapshot from 2026-09-23. This dashboard tracks selected Schema.org
Blueprints issues and one experimental work item.

| Issue | Title | Status | Lane | Next action |
|---|---|---|---|---|
| [#3629684](https://git.drupalcode.org/project/schemadotorg/-/work_items/3629684) ([note](issues/3629684.md)) | Use PHP's built-in ISO 8601 dateFormatter format for JSON-LD | Open | Test fix | Test fix committed locally. Await push approval. |
| [#3625455](https://www.drupal.org/node/3625455) ([note](issues/3625455.md)) | Additional type JSON-LD fails for translatable allowed-value labels | Needs Review | Scoped fix | Review and submit the prepared verification comment, then monitor feedback. |
| [Experimental #3611136](https://git.drupalcode.org/project/schemadotorg_experimental/-/work_items/3611136) ([note](issues/3611136.md)) | Prevent fatal error on programmatic node saves without an HTTP request in Schema.org Devel | Open | Scoped fix | Check [draft MR !16](https://git.drupalcode.org/project/schemadotorg_experimental/-/merge_requests/16) pipeline; original [Drupal.org #3623687](https://www.drupal.org/node/3623687) remains open. |
| [#3622305](https://www.drupal.org/node/3622305) ([note](issues/3622305.md)) | Convert runtime hooks to OOP hook classes and clarify service responsibilities | Active | Architecture planning | Review conventions and prepare the Allowed Formats pilot. |
| [#3279761](https://www.drupal.org/node/3279761) ([note](issues/3279761.md)) | Plan for Schema.org Blueprints 1.0.0 | Active | Roadmap | Refresh stable-release blockers and ownership. |
| [#3526047](https://www.drupal.org/node/3526047) ([note](issues/3526047.md)) | Views integration? | Active | Feature discovery | Make a maintainer scope decision on Views. |
| [#3559473](https://www.drupal.org/node/3559473) ([note](issues/3559473.md)) | Guidance Needed for Integrating Schema.org Blueprints into Existing Large/Complex Sites | Active | Documentation | Agree scope for an adoption guide. |
| [#3602690](https://www.drupal.org/node/3602690) ([note](issues/3602690.md)) | Automated Drupal 12 compatibility fixes for schemadotorg 1.0.x-dev | Needs Review | Review | Review and test the bot-managed Drupal 12 MR. |

All notes use the `1.0.x` target branch for any future local work. Local test
evidence and code changes are recorded in the applicable issue note.
