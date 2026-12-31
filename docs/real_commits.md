# The real commits behind the README's numbers

[real_commits.txt](real_commits.txt) lists all 429 commits. For each app, they're the latest 100 commits that touched `app/jobs` and the latest 100 that touched `app/mailers`, as of December 30, 2026. Two more were left out because they have no earlier version to compare with.

These are the 16 it flagged:

Flagged means the change was risky during a deploy, not that it caused a failure. That depends on how each app is deployed and what was in its queue. This project isn't affiliated with Chatwoot, Fizzy or Sure.

| App | Commit | Jobs |
|---|---|---|
| Fizzy | [b8630bdb](https://github.com/basecamp/fizzy/commit/b8630bdb249e58198c1d7d42d134d484315fa2eb) | `User::Highlights::GenerateAllJob` |
| Chatwoot | [13f66e3a](https://github.com/chatwoot/chatwoot/commit/13f66e3a880929ba633d7eff2e511bc6686cc560) | `Notification::DeleteNotificationJob` |
| Chatwoot | [3cd8cf43](https://github.com/chatwoot/chatwoot/commit/3cd8cf43ce2f85af873bae65bb60e325d1f38a60) | `AutoAssignment::AssignmentJob` |
| Chatwoot | [5d9fb553](https://github.com/chatwoot/chatwoot/commit/5d9fb55370ccd9ea01043cbfe0e74f09569602e0) | `Account::ContactsExportJob` |
| Chatwoot | [95463230](https://github.com/chatwoot/chatwoot/commit/95463230cbc32833e0fcedcc7f82d0cc096c96a2) | `AgentBots::WebhookJob` |
| Chatwoot | [c218eff5](https://github.com/chatwoot/chatwoot/commit/c218eff5ecdcb0caffc831c2157f287853cd79df) | `WebhookJob` |
| Chatwoot | [d20950c5](https://github.com/chatwoot/chatwoot/commit/d20950c5b45dfa5de2898ec9e62ef5c6b2da5515) | `Captain::Documents::ScheduleSyncsJob` |
| Chatwoot | [e441163f](https://github.com/chatwoot/chatwoot/commit/e441163f46e2b5adba6ec1ba783414d1309fb43e) | `ActionCableBroadcastJob` |
| Sure | [3b884369](https://github.com/we-promise/sure/commit/3b884369b9c8ee3b6de5ab25348a54dbd592f4ca) | `BackfillRecurringHistoryJob` |
| Sure | [68a264ca](https://github.com/we-promise/sure/commit/68a264cadf630cbd0f8af86b8fb6b94ec990a7b1) | `ImportJob`, `ProcessPdfJob` |
| Sure | [74066e4d](https://github.com/we-promise/sure/commit/74066e4d3a7f52e45e9404fca79f2c4e05c6c3c4) | `EntryScheduledSyncJob` |
| Sure | [92a67322](https://github.com/we-promise/sure/commit/92a67322938b2fcb7288bbd54d69d530db2af518) | `DeliverInsightNotificationJob` |
| Sure | [a8fac993](https://github.com/we-promise/sure/commit/a8fac993910fbe6eb5632f7d12f7fcc52af96082) | `SyncPropertyValuationsJob` |
| Sure | [bf47e765](https://github.com/we-promise/sure/commit/bf47e7657e17a3192c7293457ab230b232ec0a47) | `PlaidTransactionsRefreshAllJob`, `PlaidTransactionsRefreshJob` |
| Sure | [cb80e3b2](https://github.com/we-promise/sure/commit/cb80e3b270bb4f7ca0013324325ca3664ea83947) | `EnhanceProviderMerchantsJob` |
| Sure | [e72740ce](https://github.com/we-promise/sure/commit/e72740ce2cd4af42194565f87f323f9c345ac0a6) | `ApplyRulesJob` |

To run them again, from this folder:

```bash
sh docs/check_real_commits.sh /tmp/real_commits
```

It downloads about 300 MB from GitHub into the folder you name, and prints each commit that gets flagged.
