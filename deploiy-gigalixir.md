

gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres:[YOUR-PASSWORD]@[YOUR-SUPABASE-HOST]:5432/postgres"



gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres.vpunfymjuwypwbrrkroa:JalliSupa999777@aws-0-us-east-1.pooler.supabase.com:5432/postgres"

<!-- Changing port. - RESOLVED THE ERROR   -->

gigalixir config:set -a udo1 DATABASE_URL="postgresql://postgres.vpunfymjuwypwbrrkroa:JalliSupa999777@aws-0-us-east-1.pooler.supabase.com:6543/postgres"



<!-- TO DEPLOY  Latest code  -->

git push gigalixir main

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

