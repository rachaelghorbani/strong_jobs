# The real commits behind the README's numbers

Flagged means the change was risky during a deploy, not that it caused a failure. That depends on how each app is deployed and what was in its queue. This project isn't affiliated with any of these apps.

## Active Job

[real_commits.txt](real_commits.txt) lists all 429 commits. For each app, they're the latest 100 commits that touched `app/jobs` and the latest 100 that touched `app/mailers`, as of December 30, 2026. Two more were left out because they have no earlier version to compare with.

These are the 16 it flagged:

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

To run them again, from the top folder of this repo:

```bash
sh docs/check_real_commits.sh /tmp/real_commits
```

It downloads about 300 MB from GitHub into the folder you name, and prints each commit that gets flagged.

## Sidekiq

[sidekiq_commits.txt](sidekiq_commits.txt) lists all 696 commits. For Mastodon, Forem and Feedbin, they're the latest 200 commits that touched the job folders (`app/workers`, `app/jobs` or `app/sidekiq`), as of December 31, 2026. Diaspora only has 96.

These are the 31 it flagged. The two marked with * are probably false alarms.

| App | Commit | Jobs |
|---|---|---|
| Diaspora | [111b3cdc](https://github.com/diaspora/diaspora/commit/111b3cdc8e73b33e287a9b0b34c41f2f3c242fde) | `Workers::ReceivePrivate`, `Workers::ReceivePublic` |
| Diaspora | [2476b74d](https://github.com/diaspora/diaspora/commit/2476b74dbec83da02cfc88349461b0406e8405a7) | `Workers::DeferredRetraction` |
| Diaspora | [482cbe7f](https://github.com/diaspora/diaspora/commit/482cbe7fcc649d8fc4fad10ded72984642b67914) | `Workers::Mail::ReportWorker` |
| Diaspora | [c2b9b8ab](https://github.com/diaspora/diaspora/commit/c2b9b8ab54dea4df540ea4e5761cc29c90990cd5) | `Workers::DeferredRetraction` |
| Diaspora | [c6b53595](https://github.com/diaspora/diaspora/commit/c6b53595ec2c9205c6da7fceebfb6fa5aeccfbdb) | `Workers::DeferredRetraction` |
| Feedbin | [32c87456](https://github.com/feedbin/feedbin/commit/32c874564b065c9db6a6cc9233b01e5e662b33e4) | `BackfillChannelImages` |
| Feedbin | [3409c6ec](https://github.com/feedbin/feedbin/commit/3409c6ec4baec36f938a1dd548ca0cc979af3cf3) | `ImageCrawler::ItunesImage` |
| Feedbin | [9962c881](https://github.com/feedbin/feedbin/commit/9962c88195e215e79aca17326bee668ffdb0aa24) | `BackfillAvatarCopies` * |
| Feedbin | [a7113444](https://github.com/feedbin/feedbin/commit/a7113444fddb89fb92bde3207f5cae5ac478b962) | `BackfillImageKinds` |
| Feedbin | [d8395a5d](https://github.com/feedbin/feedbin/commit/d8395a5d2f57e1310e6491c6c508fd2bea9d1fc4) | `ImageCrawler::MicropostAvatar` |
| Feedbin | [e924e624](https://github.com/feedbin/feedbin/commit/e924e624e4656a9ed1299a85e68f42d19efdcdf3) | `BackfillChannelImages` |
| Forem | [145d7c77](https://github.com/forem/forem/commit/145d7c7752ec471b1d622a1da9992241f6eb6d71) | `Users::SendAccountDeletedEmailWorker` |
| Forem | [185c8ee2](https://github.com/forem/forem/commit/185c8ee20f9dfbc9a64d99fbe43f7a52e40c19c5) | `Billboards::TrackEmailClickWorker` |
| Forem | [186ce693](https://github.com/forem/forem/commit/186ce693de8fc0274819de0bee3360c75337a64c) | `Ga::TrackEventWorker` |
| Forem | [1df4a399](https://github.com/forem/forem/commit/1df4a399fa9604cafb694ab38007b3e601ed2442) | `Emails::BatchCustomSendWorker` |
| Forem | [20ed1511](https://github.com/forem/forem/commit/20ed15111491644fb3eb5c492635d4783b365582) | `Subforems::CreateFromScratchWorker` |
| Forem | [43286112](https://github.com/forem/forem/commit/432861123a99c551d13792fc4e7f7831444dfeae) | `Articles::UpdateDependentEmbedsWorker` |
| Forem | [549723fe](https://github.com/forem/forem/commit/549723fe2bcf664958773852549ea9e0a9cf37fe) | `UpdateUserInterestEmbeddingWorker` |
| Forem | [5fd7fad9](https://github.com/forem/forem/commit/5fd7fad9f504435c2649ec235b0be8ef08b8ad45) | `ExportContentWorker` |
| Forem | [91e93ec9](https://github.com/forem/forem/commit/91e93ec929ab9f0e393ef9e78c6679c907eed3a9) | `Pages::BustCacheWorker` |
| Forem | [ac157634](https://github.com/forem/forem/commit/ac15763445363bbb76a4407ff10ca8bfa5365591) | `Pages::BustCacheWorker` |
| Forem | [e2a1e788](https://github.com/forem/forem/commit/e2a1e7880505163f40b29b453ac5bf348570ff5a) | `Pages::BustCacheWorker` |
| Mastodon | [0114b389](https://github.com/mastodon/mastodon/commit/0114b389b012a8ab3da9e5a3e331ebe53e1cd016) | `LinkCrawlWorker` |
| Mastodon | [2b5faa2b](https://github.com/mastodon/mastodon/commit/2b5faa2ba322d22cf9b345f815db7cbf89874415) | `MergeWorker`, `UnmergeWorker` |
| Mastodon | [3c47020f](https://github.com/mastodon/mastodon/commit/3c47020f93c88eca508f07e6da9c48f44d3f6cfb) | `ActivityPub::ProcessFeaturedItemWorker` |
| Mastodon | [7996a954](https://github.com/mastodon/mastodon/commit/7996a9543dd893c772355f41a9ac41b3854fee18) | `UnfilterNotificationsWorker` |
| Mastodon | [7aa69614](https://github.com/mastodon/mastodon/commit/7aa696149f902f77c2728efacb0b0ec255b663e3) | `ActivityPub::ProcessFeaturedItemWorker`, `ActivityPub::VerifyFeaturedItemWorker` |
| Mastodon | [96c93ba8](https://github.com/mastodon/mastodon/commit/96c93ba835d3b2fef7726cf0d8a0a360870f4e78) | `ActivityPub::VerifyFeaturedItemWorker` |
| Mastodon | [a20519d6](https://github.com/mastodon/mastodon/commit/a20519d67108f05c086a54bf69b9c7e08553354c) | `LocalNotificationWorker` * |
| Mastodon | [b625f21c](https://github.com/mastodon/mastodon/commit/b625f21ceab87556c990344d586a231b6c4559e3) | `AccountRefreshWorker` |
| Mastodon | [c00ed9c9](https://github.com/mastodon/mastodon/commit/c00ed9c9135af9b06367c298484e3fb211e95f3a) | `ActivityPub::FollowersSynchronizationWorker` |

To run them again, from the top folder of this repo:

```bash
sh docs/check_real_commits.sh /tmp/sidekiq_commits "$PWD/docs/sidekiq_commits.txt"
```

It downloads about 480 MB from GitHub.
