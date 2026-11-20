#Final Project

CI checks and how to run them locally: [docs/ci.md](docs/ci.md)
### Customer Request:

Our household regularly throws away food because we forget what we have and when it expires. Checking the date on every package is tedious, and by the time we notice something has gone bad, it's too late to use it. We would like a small device in the kitchen that lets us scan groceries as we put them away. It should recognize each product from its barcode, read the expiration date printed on the package, and save both to a shared inventory. We want a phone app that shows everything we have, sorted by what expires first, and warns us a few days before something goes bad so we can use it in time. Items without barcodes, like fruits and vegetables, should be easy to add by hand, and we need a way to mark things as used up. Everyone in the house should see the same list on their own phone, our data should stay private to our household, and the whole system must be simple enough for someone non-technical to use without help.

---

### User Stories:
As a household member, I should be able to login to keep a personalized, household record of items and their respective quality.

As a household member, I should NOT be able to login if I have inputted wrong information so that my login is personalized and secure.

As a household member, I should be able to tap a button that adds items by scanning a barcode to log the item and its expiration date.

As a household member, I should be able to manually input item information so that when the barcode is unable to be scanned, I can still add items to my record.

As a household member, I should NOT be able to input an invalid expiration date ( date < current date) so that the items remain valid.

As a household member, I should be notified when items are about to expire and have them appear near the top of the list so that I am aware of spoiled/spoiling items.

As a household member, I should be able to remove items from the record so that my inventory is kept up to date.

---

### Validation Sketch:

<img width="720" height="467" alt="validation_sketch_v2" src="https://github.com/user-attachments/assets/21e99ce0-6cb7-443a-8f89-9f803c0a642f" />

*The validation sketch demonstrate the workflow of the app and user interactions Validation Sketch
###LoFi Prototype:

*The Low-Fidelity prototype shows how the application will look like at its simples form Low-Fi Prototype
<img width="971" height="692" alt="figna smart fg" src="https://github.com/user-attachments/assets/0369e5b3-bcfa-4ad2-8ae4-a7aae34cc045" />

---

### Acceptance Criteria:

### Happy Paths:
* **GIVEN** I am on the Welcome-Screen, **WHEN** I tap "Enter App", **THEN** I should be taken to the Login-Screen AND I should see input fields for "Email" and "Password" with a "Log In" button.
* **GIVEN** I am on the Login-Screen, **WHEN** I input a registered email AND I input the correct password AND I tap "Log In", **THEN** I should be taken to the Inventory-Screen.
* **GIVEN** I am logged in AND today is 09/10/2026, **WHEN** I scan a carton of milk AND its label reads "EXP 09/20/2026", **THEN** I should see "Milk – expires in 10 days" on the Inventory-Screen.
* **GIVEN** I am on the Inventory-Screen AND Spinach expires 09/12/2026 AND Cheese expires 10/01/2026, **WHEN** the screen loads, **THEN** I should see Spinach listed above Cheese.
* **GIVEN** I am on the Add-Item-Screen AND today is 09/10/2026, **WHEN** I input "Apples" for name AND I select 09/17/2026 for expiration date AND I tap "Save", **THEN** I should be taken back to the Inventory-Screen AND I should see "Apples – expires in 7 days".
* **GIVEN** Yogurt expires 09/12/2026 AND today is 09/10/2026, **WHEN** the daily expiration check runs, **THEN** I should receive a notification saying "Yogurt expires in 2 days".
* **GIVEN** I am on the Inventory-Screen, **WHEN** I tap "Eaten" on Eggs, **THEN** Eggs should be removed from the list AND I should receive no more reminders for it.

### Sad Paths:
* **GIVEN** I am on the Login-Screen, **WHEN** I input a registered email AND I input a wrong password AND I tap "Log In", **THEN** I should see "Incorrect email or password".
* **GIVEN** I am on the Login-Screen, **WHEN** I leave any input box empty AND I tap "Log In", **THEN** I should see "Please enter both email and password".
GIVEN I am on the Add-Item-Screen, **WHEN** I leave the name box empty AND I tap "Save", **THEN** I should see "Please enter an item name".
* **GIVEN** I am on the Add-Item-Screen, **WHEN** I input "Bread" for name AND I do not select an expiration date AND I tap "Save", **THEN** I should see "Please select an expiration date".
* **GIVEN** I am on the Add-Item-Screen AND today is 09/10/2026, **WHEN** I input "Bread" for name AND I select 09/01/2026 AND I tap "Save", **THEN** I should see "Expiration date cannot be in the past".
* **GIVEN** I am logged in, **WHEN** I scan an item AND the barcode cannot be read, **THEN** I should see "Barcode not recognized. Please enter the item name."
* **GIVEN** I am logged in, **WHEN** I scan an item AND the expiration date cannot be read, **THEN** I should see "Expiration date not found. Please enter the date." AND the item should show "Needs date" on the Inventory-Screen.
* **GIVEN** I am logged in, **WHEN** I scan an item AND the label only shows "MFG 08/01/2026", **THEN** I should see "Only a manufacture date was found. Please enter the expiration date."
* **GIVEN** the device has no internet connection, **WHEN** I scan an item, **THEN** the scan should be saved on the device AND the item should appear on the Inventory-Screen once the connection returns.

