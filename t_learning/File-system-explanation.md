# ================== WHAT IS EACH FILE FOR ?

Here is how the responsibilities are split:

Context (Udo.Orders) — The Core Logic (Used by EVERYTHING)
This module handles database queries (Repo) and business logic. It knows nothing about HTTP, WebSockets, conn, or JSON. Because it is independent, both your mobile API and your web app call this exact same module.



Controller (OrderController) — The REST API for Mobile Apps
This handles HTTP requests coming from your iOS or Android app. It receives HTTP parameters, calls Udo.Orders, and passes the result to OrderJSON to send JSON back to the mobile phone.




LiveView (OrdersLive / CheckoutLive) — The Web App (Sockets)
This handles interactive web pages over WebSockets. It receives user clicks/events on the website, calls Udo.Orders directly, and updates the HTML template.

How They Connect
  ┌─────────────────────────┐          ┌──────────────────────────┐
  │   Mobile App (iOS)      │          │   Web Browser (Phoenix)  │
  └────────────┬────────────┘          └────────────┬─────────────┘
               │ HTTP                               │ WebSockets
               ▼                                    ▼
┌──────────────────────────────┐       ┌──────────────────────────┐
│  OrderController (API)       │       │  CheckoutLive (Web)      │
└──────────────┬───────────────┘       └────────────┬─────────────┘
               │                                    │
               └───────────────┬────────────────────┘
                               ▼
                ┌──────────────────────────────┐
                │   Udo.Orders (Context)       │  <-- Single source of truth
                └──────────────┬───────────────┘
                               ▼
                ┌──────────────────────────────┐
                │   PostgreSQL Database        │
                └──────────────────────────────┘
Why This Matters
If you update your tax calculation or order validation logic tomorrow, you only change it once inside Udo.Orders. Your iOS app and your website will both instantly use the updated logic without duplicating database code in two different places.


