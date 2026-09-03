create the new file /compnet named 
Addressmodal bla bla


but leavet this line of code there 


 <button
-                type="button"
-                phx-click="open_schedule_modal"
-                phx-target={@myself}
-                class="flex min-w-0 flex-shrink-0 cursor-pointer items-center gap-1 rounded-full px-3 py-1.5 text-sm font-semibold whitespace-nowrap text-[#B7410E] transition-colors duration-150 ease-in-out hover:bg-gray-200"
-              >
-                <span class="truncate">{assigns[:delivery_eta] || "Schedule Delivery"}</span>
-                <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
-                  <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
-                </svg>
-              </button>
+                  type="button"
+                  phx-click="open_schedule"
+                  phx-target={@myself}
+                  class="flex min-w-0 flex-shrink-0 cursor-pointer items-center gap-1 rounded-full px-3 py-1.5 text-sm font-semibold whitespace-nowrap text-[#B7410E] transition-colors duration-150 ease-in-out hover:bg-gray-200"
+                >
+                  <span class="truncate">{assigns[:delivery_eta] || "Schedule Delivery"}</span>
+                  <svg class="h-3 w-3 flex-shrink-0 text-gray-400" fill="none" stroke="currentColor" viewBox="0 0 24 24">
+                    <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
+                  </svg>
+                </button>
             </div>

             


+      <!-- Existing header HTML ends here -->
+
+    <.live_component
+      module={UdoWeb.ScheduleModal}
+      id="schedule-modal"
+      open={@show_schedule_modal}
+    />
+


