# strong_jobs

Catch job argument changes that break during a deploy.

It's like [strong_migrations](https://github.com/ankane/strong_migrations), but for background jobs. It supports Active Job and classes that use Sidekiq directly. It compares your branch with main and warns you before you merge.

```text
$ strong_jobs check

ExportJob  app/jobs/export_job.rb:2

  - perform(user)
  + perform(user, account)

  Jobs already in the queue will break when the new code runs them:
    ArgumentError: wrong number of arguments (given 1, expected 2)
      queued at app/models/user.rb:12

  Safe way:
    1. In this deploy, let perform accept `account` with a default value, but don't send it yet.
    2. In the next deploy, start sending it.

1 unsafe job change found.
```

## The problem

A job is queued by one version of your app and can be run by another. Tests don't catch this, because they only run one version.

**Old job, new code.** This job waits in the queue for a week with one argument:

```ruby
TrialReminderJob.set(wait: 1.week).perform_later(user)
```

If you add a required argument during that week, the job fails when it finally runs.

**New job, old code.** During a deploy, some servers still run the old code. Even an optional argument is unsafe if the same deploy starts sending it:

```diff
-def perform(user)
+def perform(user, format = nil)
```

```diff
-ExportJob.perform_later(user)
+ExportJob.perform_later(user, "csv")
```

A server that hasn't updated yet picks up the new job and fails. The safe way is two deploys: accept the argument first, then send it.

Both happened to GitLab in 2022, when a new argument was added to one of its Sidekiq jobs. [Their fix](https://gitlab.com/gitlab-org/gitlab/-/merge_requests/87243) explains what went wrong.

## Setup

```bash
gem install strong_jobs
```

Then run it from your app, on the branch you want to check:

```bash
git fetch
strong_jobs check
```

You don't have to add it to your Gemfile, since it never runs inside your app. If you want your whole team and CI to use the same version, you can:

```ruby
gem "strong_jobs", group: [:development, :test], require: false
```

Then run `bundle install`, and use `bundle exec strong_jobs check`.

It compares with `origin/main` as of your last `git fetch`, so fetch first. If there's no `origin/main`, it tries `origin/master`, then your local `main` and `master`.

It needs Ruby 3.2 or newer and git. It reads your code without running it, so it doesn't need Rails to start, a database or any configuration.

| Option | What it does |
|---|---|
| `--base REF` | Compare with another branch or commit |
| `--head REF` | Check a commit instead of your files as they are now |
| `--ignore JOB` | Skip a job you know is safe. Can be used more than once. |

It exits with 0 if nothing is unsafe, 1 if something is, and 2 if it couldn't run. Warnings, such as a file it had to skip, don't change the exit code.

In CI, fetch the full git history so it can find where your branch started. In GitHub Actions, that's `fetch-depth: 0` on `actions/checkout`.

## How it decides

It finds each job whose `perform` arguments changed, then looks at the code that queues it.

- **Jobs in the queue:** would the new `perform` accept what the old code was sending? If it can't see every call, as with `perform_later(*args)`, it uses what the old `perform` accepted and says "may break".
- **Old servers:** would the old `perform` accept what the new code sends? Accepting a new argument is fine until something sends it. If a call only just started using `**options`, it can't tell what's inside, so it says "may break".
- **Retries:** `perform_now` skips the queue, unless the job uses `retry_on` or `retry_job`. Then a run that fails goes in the queue, so those calls count too.
- **Sidekiq:** the delay in `perform_in(5.minutes, id)` isn't counted, and keywords count as one hash, because that's how Sidekiq sends them. `perform_inline` and `perform_sync` never go in the queue.
- **Wrong values:** some changes don't raise an error, but give `perform` the wrong values. It warns if two arguments swap places, or if a keyword would arrive inside a hash, as when `perform(user:)` becomes `perform(user)`.

It also reads `config/recurring.yml` (Solid Queue) and `config/schedule.yml` (sidekiq-cron), and jobs queued from migrations your branch adds. If a repo has several Rails apps, each one is checked by itself, together with any code outside the apps.

## Tried on real apps

It was run on past commits that touched jobs or mailers in seven open source apps. [Here's the full list](docs/real_commits.md), and how to run it again.

**Active Job:** 429 commits from Chatwoot, Fizzy and Sure. It flagged 18 jobs in 16 commits.

- In all 18, the new code queued the job in a way the old `perform` wouldn't accept. In 15 of them the new argument was optional, which is easy to miss in review.
- 3 could also have broken jobs already in the queue.
- Every warning was checked against the code that queues the job, and each one matched a real change to what gets sent.

**Sidekiq:** 696 commits from Mastodon, Forem, Feedbin and Diaspora. It flagged 34 jobs in 31 commits.

- 32 matched the code that queues the job. The other 2 are probably false alarms. They said "may break", but nothing in the app sends the arguments they warned about.
- It missed at least 2 changes that would break on old servers. One sent its arguments with `Sidekiq::Client.push_bulk`, and the other built them with `.compact`. Both are listed below.
- It doesn't check deleted jobs, and 35 of the commits deleted a file from the job folders.

This shows the changes were risky, not that they caused failures. That depends on how each app is deployed and what was in its queue. Some of these commits may also have been deployed together with others.

## What it doesn't catch

The main ones:

- **An argument replaced by a different one in the same place.** `perform(user_id)` becoming `perform(account_id)` looks the same as a rename, so it passes, even though old jobs would use a user's id as an account's.
- **Arguments that keep their name but change type,** or a hash whose keys change
- **Deleted or renamed job classes, and mailers**
- **What's sent through a variable,** like `job_class.perform_later(user)` or a saved `job = ExportJob.set(wait: 1.hour)`. If it can see the class or its name being passed around, it falls back to what the old `perform` accepted for jobs in the queue. New arguments sent this way are missed.
- **Two pull requests that are safe alone but deployed together.** If one accepts a new argument and the next starts sending it, both pass, but they need separate deploys. To check everything you're about to deploy, compare with the commit that's live now: `strong_jobs check --base LAST_DEPLOYED_COMMIT`.

Jobs it can't see, or can't be sure about:

- Jobs whose parent class comes from a gem. It prints a warning when their arguments change. The exception is an `ApplicationJob` it can't find, which it assumes is an Active Job.
- Sidekiq added by `base.include` in a `self.included` hook, or by a module from a gem. Those jobs are skipped without a warning.
- `Sidekiq::IterableJob`, which gives its arguments to `build_enumerator` instead of `perform`
- A job that moves between Active Job and Sidekiq
- Jobs made with `Class.new(ApplicationJob)`
- Changes to the real `perform` when a prepended module has its own `perform` that calls `super`

Calls it can't see, or can't fully read:

- Jobs queued from a helper method in a parent class or concern
- Jobs queued from views (`.erb`, `.jbuilder`)
- Job names built from pieces, like `"#{type}Job".constantize`
- `Sidekiq::Client.push` and `Sidekiq::Client.push_bulk`. New arguments sent this way are missed.
- Bulk calls (`perform_bulk`, or `push_bulk` from the sidekiq-bulk gem), unless the arguments are written as a list, like `[[1, 2], [3, 4]]` or `ids.map { |id| [id, 2] }`. Ones that end in `.compact` or use `map.with_index` can't be read, so new arguments can be missed.
- `command:` tasks in `config/recurring.yml`, sidekiq-scheduler's config, and schedules kept in other files

Jobs from before your branch:

- Jobs queued before the version you're comparing with, such as ones scheduled weeks ago
- Jobs queued by migrations that are already on main. Most ran long ago, but a big backfill from yesterday could still have jobs waiting.

It can also warn when it shouldn't: `job = ExportJob.new(1); job.perform_now` is treated as queued.

## Tests

```bash
bundle install
bundle exec rake
```

One test runs 220 combinations of arguments through Active Job itself, and checks that strong_jobs predicts the same result and the same error message. On Ruby older than 3.4, it skips 3 of them, because Ruby itself behaves differently there. Three more tests do the same for calls that use `*` and `**`, for old jobs on new code and new jobs on old code.

## License

MIT
