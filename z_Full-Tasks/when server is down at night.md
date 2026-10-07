

Specification for Your Developer: Global Maintenance Mode
Objective
Implement a global application-wide maintenance mode toggle controlled via the /admin dashboard. When active, all incoming traffic to consumer-facing surfaces (web browser clients and mobile API endpoints) must be intercepted and served a friendly maintenance response, while administrative routes remain fully accessible.

Requirements
Admin Control Panel

Add a simple toggle (e.g., a radio button or switch) within the admin dashboard settings.

Provide an optional input field to customize the upbeat message displayed to users.

Persist this state securely in the database so it survives server restarts.

Request Interception (The Gateway)

Implement a centralized request filter (such as a Phoenix Plug) that evaluates the maintenance flag on every incoming request.

Exclusions: The /admin scope and any necessary static assets/health-check routes must completely bypass this check so administrators can log in and turn it off.

Multi-Platform Response Handling

Web Clients (HTML): Intercepted requests should return an HTTP 503 Service Unavailable status code accompanied by a clean, rendered HTML page featuring an upbeat message ("We're just tuning things up behind the scenes to make your experience even better. We'll be right back!").

Mobile Clients (iOS/Android via API): Intercepted requests to /api/* routes should return an HTTP 503 status code with a structured JSON payload containing a flag and the custom message (e.g., {"maintenance": true, "message": "..."}). Mobile apps should check for this response pattern globally and display a friendly blocking modal or screen.





