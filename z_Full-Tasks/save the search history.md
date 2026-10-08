Search Analytics: Developer Brief
What We Want, in One Paragraph
Whenever a customer searches in our app (for a store, an item, or a category), we want to quietly record that search so we can later see what people are looking for, how it changes over time, and, most importantly, what people search for and don't find. That data will drive decisions like which stores to onboard, which products to add, and what to promote. This is internal analytics only. Customers should notice nothing.

Why We're Building It
Know what customers actually want (top searches, trends).
Find gaps: searches that return zero results are our wish list. If many people search for a store or product we don't carry, we should add it.
Measure whether search works: of the people who search for a term, how many tap a result and add something to the cart?
Scope
Applies everywhere search exists: the web app, the iOS app, and the Android app. All three must feed the same backend path so the data is consistent. Please first find every existing search entry point (home search, in-store search, category search, API endpoints and LiveViews) and list them before building.

What to Record for Each Search
The text as typed, plus a cleaned version (lowercased, trimmed, extra spaces removed) so "Milk" and "milk " count as the same term.
Search type: store/brand, item, or category.
Where it happened (home, inside a store, etc.) and which store, if any.
How many results came back (this is the key field for finding zero-result searches).
Platform (web, iOS, Android) and delivery vs pickup mode, if known.
User ID if logged in, otherwise a consistent anonymous session ID.
Coarse location only (zip code or area). Never exact coordinates.
Timestamp.
Link Searches to What Happened Next
Record whether the person tapped a result, added an item to the cart, or left. Connect these events back to the search that caused them. This lets us measure add-to-cart rate per search term.

When to Log (Avoid Noise)
Log when the user submits a search, or pauses typing for about a second with at least 2 characters. Do not log every keystroke.
Ignore the same query from the same person within about 30 seconds.
Ignore empty or absurdly long text (set a maximum length).
Exclude admins, employees, and testers from the data.
Must Not Slow Down the App
Logging happens in the background. If logging fails, search must still work normally and the customer must never see an error. Plan for batching writes if volume grows.

Storage
Raw events table: one row per search, deleted automatically after a set period (proposal: 90 days).
Daily summary table: one row per search term per day with counts (searches, unique users, zero-result count, tap rate, add-to-cart rate). Kept long-term.
Dashboards read from the summary table so they stay fast. Use Eastern time to define a "day".
Admin Dashboard
A simple page under /admin showing:

Top searches (today, 7 days, 30 days)
Trending up or down versus the previous period
Zero-result searches (most important view)
Breakdown by store, area, and platform
Searches that led to orders
Date filters and CSV export
Privacy Rules (Required)
Detect and discard searches that look like phone numbers, emails, or street addresses instead of storing them.
Treat health and pharmacy-related searches as sensitive: store without a user ID, or only in aggregate.
If a user deletes their account, delete or anonymize their search records.
This data is internal. Never show one customer's searches to another customer or to a store.
We will update the privacy policy to mention search data collection.
Edge Cases to Handle
Bots or abuse flooding the table: rate-limit logging per user and IP.
Anonymous users: the session ID must stay stable so ten searches by one person aren't counted as ten people.
Typos and variations ("coca cola" / "coke"): start with simple cleaning only; smarter grouping can come later.
Stores we don't carry: make sure these are captured and visible, since they tell us which stores to add.
Old raw records actually get purged on schedule, and table size is monitored.
Same fields and meaning across web, iOS, and Android.
Out of Scope for Now
Search suggestions based on popular terms, spike alerts, and sharing data with store partners. Keep the design open so these can be added later.

What I'd Like Back From You Before You Start
A list of all current search entry points you found.
Your proposed table structure (in plain words is fine).
How you'll make sure logging can't slow down or break search.
Anything in this brief that seems unclear, risky, or too big for a first version, and what you'd cut.
Decisions Still Open (I'll Confirm)
How long to keep raw records (30, 90, or 180 days).
Whether searches are tied to user IDs or kept anonymous.
Who can see the dashboard (admins only for now).
Done When
Searching on web, iOS, and Android creates records with the fields above.
Zero-result searches are clearly visible in the admin dashboard.
Search speed is unchanged, and a logging failure never affects the customer.
Test and admin searches don't appear in the numbers.
Personal-looking searches are not stored.
Old raw data is deleted automatically.