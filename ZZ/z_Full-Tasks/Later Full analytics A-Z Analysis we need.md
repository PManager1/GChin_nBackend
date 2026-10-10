Search is one piece of a bigger picture. For a delivery app, the most useful tracking falls into a few groups, roughly in order of importance.

1. The Funnel: Where People Drop Off

This is probably the most valuable of all. Track each step a customer takes and how many make it to the next one:

app opened → browsed a store → added an item → opened the cart → started checkout → paid → order delivered

Every step you lose people at tells you what to fix. For example, if lots of people reach checkout but few pay, something is wrong there (fees shown too late, a confusing payment screen, a delivery window problem).

Abandoned carts deserve their own count: who filled a cart and left, which store, how much it was worth, and what the last screen was.

2. Things People Wanted but Couldn't Get

Zero-result searches are one example. Others:

Out-of-stock and substitution data: which items are most often unavailable or replaced, at which stores. This hurts customer satisfaction and shows where your picking process is weak.
Addresses outside your delivery area: people who typed an address and were told you don't deliver there. Cluster these by zip code and you'll see where to expand next.
Stores that were closed or had no delivery slots when someone tried to order.
Delivery windows that were full. If evenings are always booked, you need more drivers then.
3. Order and Money Metrics
Orders per day, per store, per hour of day, per day of week
Average basket size and average items per order
Repeat rate: how many customers order again within 7, 30, 60 days
Time from first install to first order
Fees, tips, and discount codes: how often used and how they affect order size
Cancellations and refunds, with the reason, who cancelled, and at what stage
Payment failures (declined cards, errors) because those are lost revenue you may not notice
4. Delivery Performance
Time from order placed → shopper accepts → shopping starts → pickup → delivered
How often orders are late, and by how much
Time spent in the store per order (and by store: some are just slow)
Delivery distance versus time
Orders that went unaccepted for a long time, or needed to be reassigned
5. Driver and Shopper Side
How many are online per hour versus how many orders are waiting (supply versus demand)
Offers accepted, ignored, or declined, and why
Acceptance rate and completion rate per person
Time to first order after signing up (your onboarding quality)
Where they drop off in sign-up and approval
How many go inactive after 2 to 4 weeks
6. Quality and Satisfaction
Ratings and tips, by customer, driver, and store
Complaint reasons, support contacts per order, and what they were about
Missing or wrong items reports
Voice message and chat usage per order (high chat volume often signals confusion about substitutions)
7. App Health
Crashes and errors, by app version and device
Slow screens and slow API calls
Failed uploads (images, voice messages)
Failed or delayed push notifications, and failed text message codes
Login problems: how many people request a code but never complete sign-in
What percentage of users are on old app versions
8. Growth and Marketing
Where new users come from (referral, ad, link, organic), if you can attach a source
Installs versus sign-ups versus first orders
Referral and promo code usage
Push notification open rates, and whether people turn notifications off
9. Behavior Details Worth Having
Which screens people use most, and which features they never touch
Favorite stores and reorder frequency
Whether people use "reorder" or saved lists
Scheduled versus on-demand orders
Delivery versus pickup split
What I'd Start With

You don't need all of this at once. If I were you, I'd begin with:

The funnel and abandoned carts, since they show where you're losing money
Zero-result searches and unserved addresses, since they show demand you aren't meeting
Order timing metrics, since lateness is the quickest way to lose customers
Payment failures and cancellations
Driver supply versus order demand by hour

Everything else can be added gradually.

A Few Cautions
Privacy: decide what you record about individuals versus in aggregate, and say so in your privacy policy. Avoid storing precise location history for customers unless you need it.
Tracking tools: you could build much of this yourself in Elixir, as you're doing with search. If you ever want faster results, tools like PostHog (which can be self-hosted) exist, but you said you prefer to keep things in-house, so it's reasonable to start with your own tables.
Events versus summaries: the same approach as search works here. Save raw events briefly, summarize daily, and keep the summaries long-term.
Consistency: define each metric once (for example, what counts as "late") so the numbers mean the same thing everywhere.

If you want, I can write up a brief like the search one for the funnel and abandoned-cart tracking, since that's the one I'd build first.