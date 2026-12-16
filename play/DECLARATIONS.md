# Play Console declarations (draft)

## SMS permission (Permissions Declaration Form)
Permission: SEND_SMS. Use case: emergency / physical-safety alert. Core function: the rider holds SOS on the handlebar display; after a countdown the phone texts the contacts the rider chose with name and position, and updates it every minute until stopped. Only sent after the rider sets contacts up and the countdown ends; no SMS is read, no other SMS is sent. Needs a short screen recording of: setting a contact, SOS countdown, SMS arriving.
Limits to state: countdown 5 to 15 s (8 by default), updates every minute for at most 3 hours, off until a contact is set and SMS is allowed. Fallback if refused: a variant that opens the SMS app with the text prepared (the SOS screens would then need a different wording).

## Other permissions
- ACCESS_FINE/COARSE_LOCATION: route start, rain warning, nearby places, SOS position.
- FOREGROUND_SERVICE_SPECIAL_USE (+ _LOCATION): keeps the link to the handlebar display alive during a ride. Special-use subtype text to state in the manifest and form.
- SYSTEM_ALERT_WINDOW: opens the navigation app or assistant from the background while the phone is pocketed.
- POST_NOTIFICATIONS, WAKE_LOCK, INTERNET.
- Notification access (reads the navigation app's notification for its name).
- CoMaps READ_NAVIGATION_DATA variants: live navigation data from CoMaps.

## Data safety (all processed on device; nothing collected by the developer)
- Location: used for app function, sent to Open-Meteo, Nominatim, Overpass, CityBikes as part of requests; not stored by the developer; optional.
- Personal info (name, phone numbers of emergency contacts): stored on device only.
- Data encrypted in transit: no for the link between phone and display (plain HTTP on the local network, pairing code only); yes for requests to the public services (https). Users can delete data: uninstall / remove contacts.
