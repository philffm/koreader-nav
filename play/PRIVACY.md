# Privacy policy – Velin Ride

Last updated: 2026-12-16. Contact: info@byphil.eu

Velin Ride (app name in the store: Velin Ride; in the app: Velin) is an open-source Android app (https://github.com/philffm/velin-nav) that sends navigation, music and safety information from your phone to a display on your handlebars. It has no account, no advertising and no analytics, and the developer runs no server that receives your data.

## What stays on your phone or your own display
- Navigation, music, notification and ride data are read on the phone and sent only to your own display, over your local network, normally the phone's own Wi-Fi hotspot. This link is plain HTTP, protected only by a pairing code, so use your own hotspot rather than a shared network. Nothing is sent to the developer.
- Your emergency contacts, name and settings are stored on the phone only.

## Location
Velin uses your location to start routes, to show the rain warning, to look up nearby places and bike docks, and to put your position into an emergency message. Location is not stored on any server of the developer.

## Services contacted from the phone
To work, the app sends requests that contain a rounded position or a search term to these public services:
- Open-Meteo (api.open-meteo.com): weather and elevation.
- Nominatim / OpenStreetMap (nominatim.openstreetmap.org): searching places and addresses.
- Overpass API (overpass.private.coffee, ovp.dresel.systems): nearby places such as water, cafes and toilets, and, if switched on, the street lines behind the route.
- CityBikes (api.citybik.es): bike-share stations and free docks.
- Google (maps.app.goo.gl and google.com short links): only when you share a place from a map app to Velin Ride; the app follows the short link to read the coordinates and never follows a redirect that leaves Google.
- The street lines are only loaded when you switch the street map on (it is off by default); the position is then rounded to about 100 m.
These services see your IP address and the request. Their own privacy policies apply.

## Emergency button (SMS)
When you hold SOS on the display and the countdown ends, the phone sends an SMS with your name and position to the contacts you chose, and updates it every minute until you stop it or after three hours at most. The SMS is sent by your phone and your carrier; the developer never sees it. SMS may cost money under your plan.

## Permissions
Location, SMS (emergency button only), notifications (to read the navigation app's notification and show Velin's own), display over other apps (to open your navigation app or assistant while the phone is locked in a pocket), foreground service (to keep the link alive while you ride), and network access.

## Your control
You can remove contacts, turn off permissions in Android settings, or uninstall the app at any time. Uninstalling deletes everything the app stored.

## Children
Velin is not aimed at children.

## Changes
Changes are published at this address with a new date.
