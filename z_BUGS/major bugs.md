Real issue:   **_not updating the phone number on update on the admin users table. _**

i noticed when i chagnd the pohne number from my web 's. /profile it changed the number in public usres tablut but not from the supabase's  users table.  why ?


> we can search for the restaurants saeved as tag : wing but not for wings. 



on web home page when schedule dleivery data is picked, 
1) check if its beign saved in the backend & also it needs to stick on the top of the hoem page. similar to how the address sticks. 

3) once the delivery is selected, on teh checkotu page it shoudl be preselected. showing the picked data. 


===========
when a customer takes teh avaialbility stot of a professional - the number of slots shoudl reduce on the pro's /availability page. 

===========
on checkout page if the number of items is zero that means the amount on the checkotu shodud be zero but its showing the 
$1.5, also check on the checkotu page mount functions where is it loading those pre existing values ?

@delivery_fee 2.99
  @service_fee 1.5
  @tax_rate 0.08


&& whats thsi thing ? : 
    # keep pickup = free delivery if the user switched to pickup
    delivery_fee =
      if socket.assigns[:delivery_mode] == "pickup",
        do: 0.0,
        else: Decimal.to_float(summary.delivery_fee)

&& 
Deliver to address is mock address 
===========
===========

Address update : so id update the address on select address modal 
it shows the list of addresses but then next time id click teh same thing 
it wont show me any addresses in there. 

===========
===========
When i try to update the time on the habits, it doesnt work. 



=======
=======
Quick fixes - if the user is logged in and we already have his email address and phoen number on the file / data base so on the checkout page after where user inputs his credit card  under neath that it shoudl not 

ask user for his email address and phoen number the system should check it and display the email and phone number and if the customer wants he shoudl be able to edit this fields and upon editing save that email /phone number  in the system. 

Did i miss soething here, how can we make it better ?

=======
=======

on IC it shows that Jay/ ( user name)  is your shopper, adn it has that chat icon but that chat icon doesnt work
How can we make this UI better like where will the chat window show up so that its the best UX ?

2) Theres no way for the IP to send message dont we want that ?

3) also when the chat window shows up make sure we give option to make calls to each other. 

4) how complicated would it be to send voip / voice messages to each other ?

Also when the customer on IC sends a message or 

