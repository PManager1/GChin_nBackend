
So we are using, you know, 50 cents per order or a dollar per order, but I haven't done any kind of, uh, what do you call this? Uh, uh, proper financial modeling, right? So for restaurants, it could be dollar one per order, but for the grocery, it could be a little bit more. But what I'm all I'm saying is that I need to have a config place somewhere where when I change that number, that number gets reflected everywhere on multiple pages. And also um, we need to have uh, uh, we need to have, uh, yeah, co- company name also, it has to be in config so that sometimes if it is a, uh, you know, big space shift or big shift or something else. So these things, we want to have it in the config. I'm using, uh, uh, what do you call this thing? Uh, Elixir. So I have to find out a way how to do this.




config :udo,
  company_name: System.get_env("COMPANY_NAME", "U-DO"),
  grocery_fee: System.get_env("GROCERY_FEE", "1.00"),
  restaurant_fee: System.get_env("RESTAURANT_FEE", "0.50")


