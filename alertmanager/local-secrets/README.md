# Local placeholder credentials

These files let Alertmanager start in the local Docker Compose stack. They hold
placeholder values, so notifications fail harmlessly instead of reaching anyone.

To test real notifications locally, replace a file's contents with a real webhook URL
or routing key, but **do not commit it**: run
`git update-index --skip-worktree alertmanager/local-secrets/<file>` first.
