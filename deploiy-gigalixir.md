

gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres:[YOUR-PASSWORD]@[YOUR-SUPABASE-HOST]:5432/postgres"



gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres.vpunfymjuwypwbrrkroa:JalliSupa999777@aws-0-us-east-1.pooler.supabase.com:5432/postgres"



<!-- Changing port. - RESOLVED THE ERROR   -->

gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres.vpunfymjuwypwbrrkroa:JalliSupa999777@aws-0-us-east-1.pooler.supabase.com:6543/postgres"



<!-- TO DEPLOY  Latest code  -->

git push gigalixir main

<!-- if pushing another branch -->
git push gigalixir new-branch:main

git push gigalixir auth-social:main


<!-- if pushing another branch -->
git push gigalixir new-branch:main

git push gigalixir auth-social:main



<!-- LOGS -->

gigalixir logs -a udo1

<!-- Giga Restart -->
gigalixir ps:restart




<!-- RECENT DEPLOY -->

 gigalixir ps -a udo1
{
  "cloud": "aws",
  "pods": [
    {
      "lastState": {},
      "name": "udo1-59d6968cd-zf86c",
      "sha": "e9c55143dfb7d333292e471b0530cebc5f20ab82",
      "status": "Healthy",
      "version": "3"
    }
  ],
  "region": "us-east-1",
  "replicas_desired": 1,
  "replicas_running": 1,
  "size": 0.4,
  "stack": "gigalixir-26",
  "unique_name": "udo1"
}


<!-- Throw away commit  -->

Gigalixir only deploys by git push, so the code has to be in a commit. But that’s less of a problem than it sounds: a commit is private until you push it to GitHub. You can make a throwaway commit, send it to gigalixir only, and keep your real history clean.

Two easy ways:

Option 1: a test branch (simplest)
A branch is a separate line of commits that doesn’t touch main.

git checkout -b test-offers          # make a test branch
git add -A
git commit -m "wip: test offers"     # commit only on this branch
git push gigalixir test-offers:main -f   # deploy this branch to gigalixir
test-offers:main means “deploy my test branch as if it were main.”
-f (force) is needed because gigalixir’s copy may not match your branch.
Nothing goes to GitHub. Your main branch is untouched.
When it works: switch back to main, bring the changes over, and commit them properly.

Option 2: commit, deploy, then undo the commit

git add -A
git commit -m "wip"
git push gigalixir HEAD:main -f      # deploy
git reset --soft HEAD~1              # undo the commit, keep your changes

reset --soft removes the commit but keeps all your file changes, as if you never committed. Gigalixir still runs the code.

If a test deploy breaks the server:

gigalixir releases:rollback -a udo1