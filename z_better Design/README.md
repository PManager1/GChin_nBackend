# fix the shitty extra div from checkout page i had to remove this div 

 @impl true
   def render(assigns) do
     ~H"""
-    <div class="min-h-screen bg-gray-50 py-8 px-4 sm:px-6">

