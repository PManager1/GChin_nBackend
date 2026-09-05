TRUNCATE TABLE 
  public.addresses, 
  public.brand_location_reviews, 
  public.carts, 
  public.delivery_slots, 
  public.favorites, 
  public.notifications, 
  public.orders, 
  public.payments, 
  public.profiles, 
  public.reviews, 
  public.service_profiles, 
  public.transactions, 
  public.trips, 
  public.login_tokens, 
  public.otp_codes 
RESTART IDENTITY CASCADE;