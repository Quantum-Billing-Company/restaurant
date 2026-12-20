# Quantum Restaurant: free offline restaurant and cafe POS

A point of sale and management app for restaurants and cafes on Android and Windows. It runs fully offline: orders, tables, the menu and customers stay in a database on the phone, tablet or PC, and one Windows PC or Android tablet can serve the restaurant's other devices on the local network.

**Website:** [docs/](docs/index.html), for https://quantum-billing-company.github.io/restaurant/ · [Privacy policy](docs/privacy.html)

**Languages:** English and العربية (right-to-left), for the screens and for every printout.

## Features

- **Orders**
  - Dine-in, takeaway and delivery, each with its own number. Order types can be turned off in Settings.
  - A table's order stays open: add rounds as guests order more, and each round goes to the kitchen on its own ticket.
  - Status from pending (QR orders waiting for staff) to open, ready, on the way and done. Delivery orders have an address, a fee and a driver.
  - Discount and service charge per order, notes per item, move a table's guests to another table and change the number of guests.
  - Pay in one step or split the bill in two, three or four, with cash and change, card, prepaid credit or on the customer's account. The final bill is the tax invoice.
- **Tables:** tables by area with seats, a floor plan colored by state (free, reserved, seated, cooking, ready, bill asked, waiter called), and a QR card for every table, printed six to an A4 page.
- **Kitchen screen:** orders by station (kitchen or counter) with how long each has waited and a warning color after a set number of minutes, a beep for new orders, items marked cooking and ready, and the screen kept awake.
- **Two printers**
  - Printer 1 prints receipts and bills at the counter. Printer 2 prints kitchen tickets for each round and for cancelled items.
  - Each printer can be a network receipt printer (ESC/POS on port 9100), a Windows or Android printer, or the print dialog. With no kitchen printer, kitchen tickets go to printer 1.
  - 80 mm or 58 mm rolls, one to three copies, a test print and the cash drawer.
  - Devices connected to the restaurant server can print on the server's printers.
- **QR menu ordering**
  - The restaurant server also serves a menu page to guests' phones on the restaurant's Wi-Fi, with no app to install and nothing loaded from the internet.
  - Guests scan their table's card, order with today's prices, follow the order, ask for the bill or call the waiter. A counter QR code takes takeaway orders.
  - Each QR order waits for staff to accept it, or goes straight to the kitchen if you choose. Orders per phone are limited to stop abuse.
- **Menu:** categories, descriptions, prices and costs, a station for each item, sold out in one tap, which items show on the QR menu, and stock for bottled drinks. A sample menu and 12 tables are added on the first start, in Arabic or English.
- **Reservations and catering:** table bookings with guests, time and table, a clash check, confirmations and reminders by WhatsApp or email, and seating the guests straight into an order.
- **Customers**
  - Found by phone, with a duplicate check. Address, notes, discount, and business details (CR and VAT number, checked) for companies.
  - Prepaid credit with a bonus on top-ups, orders paid from it, payments on account and a statement.
  - WhatsApp messages when an order is ready or on its way, with a link to follow it, in the restaurant's own words.
- **Restaurant server for several devices**
  - Turn on the restaurant server on the Windows PC or an Android tablet in Settings › Restaurant server. It shows its addresses, a pairing code and a QR code.
  - Tills, waiters' phones and the kitchen tablet on the same network connect by scanning the code, finding the server on the network or typing its address. They then read and write the server's database, so every device sees the same tables and orders.
  - ZATCA signing and reporting run on the server for every device.
- **Staff:** managers, cashiers, waiters, chefs and drivers with working hours, salary and commission. With one person, nothing asks for staff.
- **Saudi Arabia (ZATCA)**
  - Tax invoices with the QR code.
  - Phase 2 (Fatoora): connect the device with an OTP, each final bill is signed and reported, and voiding a signed invoice issues a credit note, as in Quantum POS.
- **Reports** with PDF export: orders, menu items, tables, deliveries, staff, customers, sales, product profit, tax, expenses, purchases, receivables, payables and stock.
- **Purchases and expenses** with restaurant expense categories, and suppliers.
- **Backup and restore** of the whole database to a single file.

## Windows

- **Install:** `quantum-restaurant-setup.exe` installs for the current user, with no admin prompt.
- **Data:** the database is in `%APPDATA%\QuantumRestaurant`, never in the program folder. Upgrades keep it, and uninstalling asks before it deletes it.
- **Updates:** the app checks the latest GitHub release and offers the new version.
- **Restaurant server:** listens on port 8787 (changeable) and answers discovery on UDP 8788. The QR menu uses the same port. Windows may ask to allow it through the firewall the first time.
- `QUANTUM_RESTAURANT_DB` set to a file path makes the app use that database file instead.

## License

[PolyForm Shield 1.0.0](LICENSE), Copyright (c) 2026 Quantum Billing, LLC.

Bundled fonts are under the SIL Open Font License: [Cairo](assets/fonts/Cairo-OFL.txt) for body text and [Lalezar](assets/fonts/Lalezar-OFL.txt) for Arabic headings.

You can use the app for free, including to run a restaurant or business. You may not sell it, or use its code to provide a product that competes with it.

Need branches, accounting or more users? See [Quantum Billing](https://www.quantum-billing.com/en), from the same team.

## Building

No local Flutter install is needed. The GitHub Actions workflows handle it:

- [`.github/workflows/android.yml`](.github/workflows/android.yml) runs `flutter create`, builds the APK and AAB and uploads them as artifacts. A `v*` tag publishes to Google Play when the Play key is set.
- [`.github/workflows/windows.yml`](.github/workflows/windows.yml) builds the Windows app, the zip and the Inno Setup installer ([`installer/quantum-restaurant.iss`](installer/quantum-restaurant.iss)), then checks that an upgrade and an uninstall keep the data.
- [`.github/workflows/zatca.yml`](.github/workflows/zatca.yml) runs the tests, including a live onboarding and reporting with ZATCA's developer portal.
- [`.github/workflows/screenshots.yml`](.github/workflows/screenshots.yml) takes the store and website screenshots on an Android emulator, in English and Arabic.

To build locally instead (use `--platforms windows` for Windows):

```sh
flutter create --org com.quantumbilling --project-name restaurant_manager --platforms android .
flutter pub get
flutter run
```
