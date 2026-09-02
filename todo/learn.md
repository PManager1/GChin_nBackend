1. :bk (Lowercase atom) = The Application Name
In Elixir, anything starting with a colon (:bk) is called an atom.
When you see config :bk, ..., it means: "Configure the overall application named bk."
It acts as a global namespace key so Elixir's configuration system knows which settings belong to your specific project.

2. Bk (Uppercase module) = The Elixir Module Name
In Elixir, module names must always start with an uppercase letter (Bk, Bk.Repo, BkWeb.Endpoint).
When you see Bk.Repo, it is pointing to a specific module file (lib/bk/repo.ex) that Elixir compiled into memory.


