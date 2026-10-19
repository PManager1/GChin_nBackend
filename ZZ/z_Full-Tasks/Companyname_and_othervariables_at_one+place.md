The right place already exists: your backend is the one source, and the apps read it through the app config endpoint. No admin page needed for now.

How it should work
One place for the values: the config.exs block we just talked about. Company name, support email, support phone if you have one, anything customer-facing like that.
Web: reads them directly with Udo.company_name() and Udo.support_email().
All four apps: get them from /api/v1/appconfig, the same endpoint that already sends the Stripe key, map keys and the social login switch. He just adds companyName and supportEmail to it.
Every place in the web and the four apps that has “U-DO” typed in by hand gets replaced with that value.

Change the name once, deploy, and the web and all four apps show the new name.

Config file or admin page?
Config file: changing it means edit one line, commit, deploy. No new table. A typo can’t go live without you seeing it.
Admin page: you change it instantly, without a deploy. But it needs a new database table and an admin screen, which is more work, and a typo goes live immediately.

A company name changes maybe once or twice ever. Your rename to BigShift (or whatever you pick) is one of those times. A deploy for that is no problem. So use the config file now. If you ever change these things often, move them to an admin page later. The apps won’t notice, since they still read the same endpoint.

What can’t change from the server

Be aware of these, so you’re not surprised:

The app name under the icon, the icon itself, and the App Store / Play Store listing. These are baked into each app build and the store pages. A rename means a new app build and updating the listings.
The launch (splash) screen, if it shows the name or logo. That’s also baked into the build.
Technical names stay as they are, like u-do://, the bundle IDs and the database. Customers never see them, and changing them breaks things.
Tell the developer
Put company name and support email together in one block in config.exs, and remove the company name from runtime.exs.
Add companyName and supportEmail to /api/v1/appconfig.
Find every hand-typed “U-DO” and support email in the web and the four apps that customers can see, and use the config value instead. That includes the terms and privacy pages and push notification text.
The apps must save the last values they got and ship with a built-in default. That way, if a phone is offline or the server is slow, the app still shows a name, not a blank.
Don’t rename technical names like u-do://, bundle IDs or database names.

This is a separate job from the login fixes, so make it its own small ticket after those are done.