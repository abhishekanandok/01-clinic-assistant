> 📚 [README](README.md) · **Product guide** · [Architecture](docs/architecture.md) · [Setup](docs/setup.md) · [Bot prompt](prompts/receptionist.md)

# WhatsApp AI Receptionist for Clinics: Product Guide

> A receptionist that works on your clinic's WhatsApp number 24 hours a day. It answers questions, books, moves and cancels appointments, reminds patients the day before, and calls your staff in whenever a human is needed.

This guide is for clinic owners, front-desk staff and doctors. It explains what the assistant does, how patients and staff use it, and what it does not do. No technical knowledge is needed.

The examples use a fictional clinic, **Sunrise Dental Clinic** in Bengaluru, with two doctors:
- **Dr. Priya Sharma**: general and cosmetic dentistry
- **Dr. Arjun Mehta**: braces, aligners and kids' dentistry

Open Monday to Saturday, 10:00 AM–2:00 PM and 5:00 PM–8:00 PM, with 30-minute appointments. Closed on Sundays.

---

## Contents
1. [Why a clinic needs this](#1-why-a-clinic-needs-this)
2. [Features at a glance](#2-features-at-a-glance)
3. [How patients use it (with example chats)](#3-how-patients-use-it)
4. [What happens in Google Calendar](#4-what-happens-in-google-calendar)
5. [How staff use it](#5-how-staff-use-it)
6. [When Telegram messages are sent](#6-when-telegram-messages-are-sent)
7. [How it helps doctors](#7-how-it-helps-doctors)
8. [The admin dashboard](#8-the-admin-dashboard)
9. [A day in the life](#9-a-day-in-the-life)
10. [Scope: what it does and does not do](#10-scope-what-it-does-and-does-not-do)
11. [Safety, privacy and reliability](#11-safety-privacy-and-reliability)
12. [What you need to go live](#12-what-you-need-to-go-live)
13. [Frequently asked questions](#13-frequently-asked-questions)

---

## 1. Why a clinic needs this

Most patients in India contact a clinic on WhatsApp first, and most clinics struggle to keep up:

| The everyday problem | What the assistant does |
|---|---|
| Messages arrive at 11 PM or on Sunday, nobody replies, and the patient books elsewhere. | Replies within seconds, at any hour. |
| The front desk answers "timings?", "fees?" and "parking?" fifty times a day. | Answers these from your own clinic information, the same way every time. |
| Booking over chat takes 6–10 messages of back-and-forth. | Checks real free slots and offers them as buttons the patient taps. |
| Double bookings happen when two people take the same slot. | Makes double booking impossible; the system blocks it. |
| Patients forget, and no-shows waste the doctor's time. | Sends an automatic reminder the evening before, and the patient confirms with one tap ("1"). |
| Staff don't know what happened overnight. | Sends a summary to staff every morning at 8 AM. |
| An urgent message gets buried. | Spots emergencies, replies with emergency guidance, and alerts staff instantly. |

The result is faster replies, fewer missed bookings, fewer no-shows and a calmer front desk.

---

## 2. Features at a glance

**For patients (on WhatsApp)**
- **Answers questions:** timings, address and map, fees, doctors, services, parking, insurance and payment options, all taken only from the clinic's own information.
- **Understands everyday language** in **English, Hindi and Hinglish**, for example "kal shaam 5 baje", "parson subah" or "next Monday evening".
- **Understands voice notes:** a patient can just speak, and the assistant listens and replies.
- **Books appointments:** shows real free slots as a tappable list, collects the patient's name and reason, confirms, then books.
- **Reschedules and cancels:** finds the patient's booking by their phone number and confirms before changing anything.
- **Reminds patients** the evening before. Reply **1** to confirm, **2** to reschedule.
- **Knows when the clinic is closed** (Sundays and holidays) and offers the next open day.
- **Hands over to a human** for emergencies, medical questions, complaints, or whenever the patient asks for a person.
- **Respects privacy:** a one-time privacy note on the first message, and **STOP** turns off reminders.

**For staff**
- **Commands on WhatsApp:** `/today`, `/resume`, `/block`, `/reply`.
- **Telegram alerts** for handoffs, messages that need a human, and system problems.
- **Daily 8 AM summary** on Telegram.
- **Admin dashboard (web page):** see everything, read conversations, and edit appointments, doctors, hours, holidays, FAQs and the assistant's instructions.

**For doctors**
- Every booking appears in **Google Calendar** with the patient's name, reason and phone number, and moves or disappears automatically when the patient reschedules or cancels.

---

## 3. How patients use it

Patients don't install anything. They message the clinic's WhatsApp number as they would message a person. In the examples below, 👤 is the patient and 🦷 is the assistant.

### 3.1 First message: greeting and privacy note

The very first time someone writes, the assistant sends a one-line privacy note before answering:

> 👤 Hi
>
> 🦷 We store your name and number only to manage appointments. Reply STOP anytime.
>
> 🦷 Hi! Welcome to Sunrise Dental Clinic. How can I help you today: book an appointment, or ask about timings and fees?

### 3.2 Asking questions (FAQ)

The assistant replies in the patient's own style: Hinglish to Hinglish, Hindi to Hindi, English to English.

> 👤 Hi, timings kya hai?
>
> 🦷 Sunrise Dental Clinic ke timings: Monday–Saturday 10:00 AM–2:00 PM aur 5:00 PM–8:00 PM. Sunday clinic band rehta hai.

> 👤 Root canal ki fees kitni hai?
>
> 🦷 Root canal treatment ₹6,000 per tooth se start hota hai (crown extra hai). Chahein to main consultation book kar doon?

> 👤 Is there parking?
>
> 🦷 Yes, there's free parking for 4 cars in the building basement, and two-wheeler parking at the front. A lift is available too.

> 👤 क्या आप बीमा (insurance) लेते हैं?
>
> 🦷 हम कैशलेस बीमा नहीं लेते, लेकिन आपको पूरा बिल और ट्रीटमेंट नोट्स देते हैं ताकि आप अपनी बीमा कंपनी से क्लेम कर सकें।

If the answer isn't in the clinic's information, the assistant says so and offers to connect the patient with staff. **It never makes up fees, timings or services.**

### 3.3 Booking an appointment

> 👤 Kal shaam ko daant ki safai ke liye appointment chahiye
>
> 🦷 Kal (Sun 13 Dec) clinic band hai. Daant ki safai ke liye next available slots ye hain:
> • Mon 14 Dec, 5:00 PM: Dr. Priya Sharma
> • Mon 14 Dec, 5:30 PM: Dr. Priya Sharma
> • Mon 14 Dec, 6:00 PM: Dr. Priya Sharma
>
> &nbsp;&nbsp;&nbsp;&nbsp;**[ Choose a slot ]** ← a WhatsApp button that opens a list of slots
>
> 👤 *(taps "Mon 14 Dec, 5:30 PM, Dr. Priya Sharma")*
>
> 🦷 Mon 14 Dec, 5:30 PM with Dr. Priya Sharma. Apna full name aur visit ka reason bata dijiye?
>
> 👤 Rahul Verma, teeth cleaning
>
> 🦷 Confirm kar dein: Mon 14 Dec, 5:30 PM, Dr. Priya Sharma, Rahul Verma, teeth cleaning. Book kar doon?
>
> 👤 Haan
>
> 🦷 Booked! Mon 14 Dec 2026, 5:30 PM with Dr. Priya Sharma.
> Sunrise Dental Clinic, 2nd Floor, 14 Lake View Road, Indiranagar, Bengaluru (above Green Leaf Pharmacy).

**What made this work:**
- **The assistant understood the words.** "Kal shaam" means tomorrow evening, and it knew tomorrow is a Sunday, when the clinic is closed.
- **It only offered times that are really free.** It checked the clinic's live schedule, not a guess.
- **It always confirms before booking.** It needs the slot, the patient's name and the reason, and books only after a clear "yes".
- **Doctors' calendars stay balanced.** If no doctor is requested, it offers the doctor with fewer bookings that day.

Patients can also ask for a specific doctor ("Dr. Mehta ke saath braces consultation") or a time of day ("subah", "afternoon", "evening").

### 3.4 Voice notes

Many patients prefer to speak. They can send a voice note in Hindi, English or Hinglish:

> 👤 🎤 *(voice note)* "कल शाम को दांत की सफाई के लिए अपॉइंटमेंट चाहिए"
>
> 🦷 कल (रविवार) क्लिनिक बंद है। सोमवार शाम के ये स्लॉट खाली हैं: 5:00 PM, 5:30 PM, 6:00 PM (Dr. Priya Sharma). कौन सा चाहिए?

The assistant listens to the voice note, understands it, and continues the conversation in the same language.

### 3.5 When the clinic is closed

> 👤 25 December ko subah appointment mil sakta hai?
>
> 🦷 25 December ko clinic Christmas ki chhutti ki wajah se band hai. Next available: Sat 26 Dec, 10:00 AM / 10:30 AM / 11:00 AM (Dr. Priya Sharma).

Sundays and every holiday in the dashboard are treated as closed. Staff can close a date at any time, for example for a conference (see `/block` in section 5).

### 3.6 Rescheduling

> 👤 Mera appointment shift karna hai, Tuesday chalega?
>
> 🦷 Aapka appointment: Mon 14 Dec, 5:30 PM with Dr. Priya Sharma. Tuesday ko ye slots free hain: 10:00 AM, 11:30 AM, 6:00 PM. Kaunsa chahiye?
>
> 👤 6 baje
>
> 🦷 Aapka Mon 14 Dec, 5:30 PM appointment Tue 15 Dec, 6:00 PM par shift kar doon (Dr. Priya Sharma)?
>
> 👤 Yes
>
> 🦷 Done! Ab aapka appointment Tue 15 Dec, 6:00 PM, Dr. Priya Sharma ke saath hai.

A rescheduled appointment stays with the **same doctor**, and the Google Calendar event moves automatically.

### 3.7 Cancelling

> 👤 Mera appointment cancel karo
>
> 🦷 Aapke 2 appointments hain, kaunsa cancel karna hai?
> 1) Mon 14 Dec, 5:30 PM, Dr. Priya Sharma (teeth cleaning)
> 2) Mon 14 Dec, 6:00 PM, Dr. Arjun Mehta (filling)
>
> 👤 6 baje wala
>
> 🦷 Kya aap Mon 14 Dec, 6:00 PM ka appointment Dr. Arjun Mehta ke saath cancel karna chahte hain? (Yes/No)
>
> 👤 Haan
>
> 🦷 Done. Mon 14 Dec, 6:00 PM wala appointment cancel ho gaya.

A patient can only see and change **their own** appointments, the ones booked from their WhatsApp number. Nobody can cancel someone else's booking.

### 3.8 The reminder the evening before

At **6:00 PM** every day, every patient with an appointment the next day gets a reminder:

> 🦷 Hi Rahul, reminder: your appointment at Sunrise Dental Clinic with Dr. Priya Sharma is tomorrow at 5:30 PM. Reply 1 to confirm, 2 to reschedule.
>
> 👤 1
>
> 🦷 ✅ Thank you! Your appointment on Mon 14 Dec, 5:30 PM with Dr. Priya Sharma is confirmed. See you then!

If the patient replies **2**, the assistant starts a rescheduling conversation and offers new slots.

> WhatsApp only lets a business start a conversation with an **approved message template**. That's why the reminder wording is fixed and was submitted to Meta for approval.

### 3.9 Emergencies

> 👤 Mere daant se bahut khoon aa raha hai
>
> 🦷 This needs urgent attention. If it is a medical emergency, call 108 or 112 now. Otherwise please call the clinic on +91 80 4000 1234 or come in straight away. Our staff will contact you shortly.

At the same moment:
- **Staff are alerted:** a Telegram message goes out immediately (see section 6).
- **The assistant goes quiet** for this patient, so a human takes over. Anything else the patient writes is forwarded to staff instead of being answered by the assistant.

Words like bleeding, severe pain, swelling, injury, fever or "emergency" trigger this, in any language ("khoon", "bahut dard", "sujan"…).

### 3.10 Medical questions

The assistant **never gives medical advice**. It never diagnoses, suggests medicines or says whether something is serious.

> 👤 Daant mein dard hai, kaunsi painkiller lun?
>
> 🦷 Main dawai suggest nahi kar sakta. Doctor aapko check karke sahi advice denge. Kya main aaj ya kal ka appointment book kar doon?

If the patient insists, the assistant hands the conversation to staff.

### 3.11 Asking for a human

> 👤 Mujhe kisi insaan se baat karni hai
>
> 🦷 Bilkul, maine staff ko inform kar diya hai. Koi staff member yahin WhatsApp par jaldi reply karega.

The assistant also hands over by itself when a patient is upset or complaining, or when it still doesn't understand after two tries.

### 3.12 Photos, stickers and other messages

The assistant reads **text and voice notes**. If a patient sends a photo, sticker, document or location, it politely asks them to type or send a voice note instead.

### 3.13 Unsubscribing

> 👤 STOP
>
> 🦷 You're unsubscribed. We won't send you reminders. Reply START to turn them back on. You can still message us anytime.

---

## 4. What happens in Google Calendar

The clinic's **booking system is the master record**, and Google Calendar is a **copy for the doctors**. Every change made by a patient on WhatsApp shows up in the doctor's calendar within seconds:

| Patient action | In Google Calendar |
|---|---|
| Books | A new **30-minute event** is created |
| Reschedules | The **same event moves** to the new time |
| Cancels | The event is **deleted** |

**What a calendar event looks like:**

```
Title:     Rahul Verma — teeth cleaning (Dr. Priya Sharma)
When:      Mon 14 Dec 2026, 5:30 PM – 6:00 PM (India time)
Where:     2nd Floor, 14 Lake View Road, Indiranagar, Bengaluru 560038
Details:   Booked via WhatsApp receptionist
           Patient: Rahul Verma
           Phone: +91 70507 41633
           Reason: teeth cleaning
           Appointment #12
Reminder:  the calendar's default reminder
```

**Good to know:**
- **Each doctor can have their own calendar.** In the dashboard, set the doctor's *Google calendar id* and that doctor's bookings go there. By default all bookings go to the clinic's main calendar.
- **Availability comes from the booking system, not the calendar.** Blocking time in Google Calendar does **not** stop bookings. To close time, use holidays (`/block`) or change working hours in the dashboard.
- **If Google Calendar is down,** the booking is still saved and confirmed to the patient. Only the calendar copy is skipped.
- **Dashboard edits don't update the calendar.** Changing an appointment's time in the dashboard changes the record only, so update the calendar by hand or let the patient reschedule through WhatsApp.

---

## 5. How staff use it

Staff use the assistant in three ways: **WhatsApp commands**, **Telegram alerts** and the **web dashboard**.

### 5.1 Staff commands on WhatsApp

Staff phone numbers are registered in the dashboard (**Clinic setup → Staff**). Add a number there and it works from the next message. When a staff member messages the clinic number, the assistant treats it as a **command**, not a patient chat. Staff never get patient-style replies.

| Command | What it does |
|---|---|
| `/today` | Lists today's appointments, grouped by doctor |
| `/resume 917050741633` | Turns the assistant back on for that patient after a handoff |
| `/block 2026-12-31 Year-end` | Closes the clinic on that date, and lists any bookings that need to be moved |
| `/reply 917050741633 <message>` | Sends a message to the patient **from the clinic's number** |
| anything else | Shows the list of commands |

**Example: checking today's list**

> 👩‍⚕️ /today
>
> 🦷 📅 Today, Mon 14 Dec
>
> Dr. Priya Sharma
> • 10:00 AM  Anita Rao, scaling  [confirmed]
> • 5:30 PM  Rahul Verma, teeth cleaning  [booked]
>
> Dr. Arjun Mehta
> • 11:00 AM  Kabir Shah, braces check  [booked]

**Example: handling an emergency handoff**

> *(Telegram alert arrives: Rahul reports heavy bleeding)*
>
> 👩‍⚕️ /reply 917050741633 Hi Rahul, this is Neha from Sunrise Dental. Please come in now, Dr. Priya will see you at 11:30. Press a clean gauze on the area till then.
>
> 🦷 ✉️ Sent to +917050741633.
>
> *(Rahul sees the message from the clinic's own number. Once he has been seen:)*
>
> 👩‍⚕️ /resume 917050741633
>
> 🦷 ✅ Bot resumed for +917050741633.

**Example: closing the clinic for a day**

> 👩‍⚕️ /block 2026-12-15 Dentist conference
>
> 🦷 ⛔ Tue 15 Dec 2026 is now blocked. The bot will not offer slots on that day.
>
> ⚠️ These existing appointments need to be moved:
> • 10:00 AM Kabir Shah (+919xxxxxxxxx)

### 5.2 Telegram

The clinic's alerts go to a Telegram chat, which can be a group with the owner, front desk and doctors. Section 6 explains exactly when messages arrive.

### 5.3 The dashboard

A password-protected web page for everything else. See [section 8](#8-the-admin-dashboard).

---

## 6. When Telegram messages are sent

Telegram is the clinic's **alarm bell**. It only buzzes when something needs a human or when it's time for the daily summary.

| When | Telegram message | What staff should do |
|---|---|---|
| **Handoff:** emergency, medical question, complaint, "talk to a human", or the assistant is stuck | 🙋 **HANDOFF** with reason, patient name and number, a 2-line summary, and ready-made `/reply`, chat and `/resume` instructions | Contact the patient. When done, send `/resume <number>`. |
| **A paused patient writes again** (after a handoff and before `/resume`) | ⏸️ **Message from <patient>, bot is paused:** with the message text (or "[voice note]") | Reply with `/reply` or call the patient. |
| **Every morning at 8:00 AM** | ☀️ **Daily summary**: today's appointments by doctor, yesterday's cancellations, no-shows and handoffs, and anyone still waiting for staff | Read it at the start of the day. |
| **Something broke** (e.g. the AI service or WhatsApp is down) | 🚨 **n8n error** with what failed, the error message and a link to the technical details | Tell the person who maintains the system. The patient has already received an apology. |

**Example handoff alert:**

```
🙋 HANDOFF: emergency
Patient: Rahul Verma (+917050741633)

Patient reports heavy bleeding from a tooth.
Emergency guidance sent; asked to call or visit the clinic.

The bot is paused for this patient. Reply from the clinic number with:
/reply 917050741633 <message>
or chat directly: https://wa.me/917050741633
When done, send /resume 917050741633
```

**Example daily summary (8:00 AM):**

```
☀️ Sunrise Dental: daily summary, Mon 14 Dec

📅 TODAY
Dr. Priya Sharma
• 10:00 AM  Anita Rao — scaling  [confirmed]
• 5:30 PM  Rahul Verma — teeth cleaning  [booked]

Dr. Arjun Mehta
• 11:00 AM  Kabir Shah — braces check  [booked]

❌ CANCELLED YESTERDAY
• Mon 14 Dec, 6:00 PM Rahul Verma with Dr. Arjun Mehta

🚫 NO-SHOWS YESTERDAY
None

🙋 HANDOFFS YESTERDAY
• 9:41 PM +919xxxxxxxxx: emergency

⏸️ STILL PAUSED NOW
None
```

Telegram is **not** used for routine bookings, FAQs or reminders; those are handled automatically and appear in the dashboard and the summary.

---

## 7. How it helps doctors

- **A calendar that keeps itself up to date.** Bookings, moves and cancellations appear in Google Calendar automatically, with the patient's name, reason and phone number.
- **Fewer no-shows.** Every patient gets a reminder the evening before and confirms with one tap. Confirmed appointments are marked so the doctor knows who is definitely coming.
- **A balanced schedule.** When a patient has no preference, the assistant offers the doctor with fewer bookings that day.
- **The reason for each visit, in advance.** Every booking records why the patient is coming (cleaning, filling, braces check…), so the doctor can prepare.
- **No interruptions for routine questions.** Timings, fees and directions are answered without anyone picking up a phone.
- **Urgent cases surface immediately** through Telegram, instead of sitting unread in a chat list.
- **Medical decisions stay with the doctor.** The assistant never advises on treatment, and medical questions always come to a human.
- **A morning overview** of the day's patients, by doctor, at 8 AM.

---

## 8. The admin dashboard

A private web page at **`https://<your-domain>/dashboard/`**, protected by a username and password. It works on a computer or a phone.

| Page | What you can see and do |
|---|---|
| **Overview** | Today's and this week's appointment counts, messages in the last 24 hours, handoffs, cancellations and errors. Upcoming appointments, where you can change the status (confirmed, completed, no-show…). Patients waiting for staff, with **Resume bot**. Recent activity. |
| **Appointments** | Every booking with Upcoming / Today / All views, search and a status filter. Click one to edit it. |
| **Conversations** | Every patient who has chatted, whether the assistant is active or paused, and **View chat** to read the conversation like WhatsApp. **Pause bot**, **Resume bot**, and **Clear bot memory** to start the assistant fresh with a patient. |
| **Patients** | Names, numbers, upcoming appointments, and whether they opted out of reminders. Edit details or jump to a patient's appointments or chat. |
| **Doctors** | Add or edit doctors and their speciality, set each doctor's Google Calendar, and mark a doctor inactive. |
| **Working hours** | Each doctor's sessions per weekday (e.g. Monday 10:00–14:00 and 17:00–20:00) and slot length. Changes immediately affect which slots are offered. |
| **Staff** | Which WhatsApp numbers can use staff commands. Add a new receptionist or doctor, or switch off someone who has left. |
| **Holidays** | Dates the clinic is closed. Add one and the assistant stops offering that day. |
| **Clinic info & FAQ** | Name, address, map link, phone, emergency message, and the **FAQ** the assistant answers from (fees, services, insurance, parking…). Edits take effect from the next message. |
| **Bot prompt** | The assistant's instruction sheet: tone, rules and safety guidelines. Edit it, save it as a custom version, or reset to the original. |
| **Activity log** | A timeline of everything: bookings, cancellations, handoffs, staff commands, dashboard edits and errors. |
| **Inbound messages** | Every message received, including transcribed voice notes. |

**Common tasks:**
- **New fee for whitening:** Clinic info & FAQ → edit the fees list → Save. The next patient who asks gets the new price.
- **Dr. Mehta now works Saturday mornings only:** Working hours → filter by Dr. Arjun Mehta → delete the Saturday evening row.
- **Mark yesterday's no-shows:** Overview or Appointments → change the status to *no_show*. It shows up in the next morning's summary.
- **See what a patient talked about before calling them back:** Conversations → View chat.
- **The assistant should sound more formal:** Bot prompt → adjust the "How to reply" section → Save as custom prompt.

Every change made in the dashboard is recorded in the Activity log.

---

## 9. A day in the life

| Time | What happens |
|---|---|
| **8:00 AM** | ☀️ Daily summary arrives on Telegram. |
| **9:15 AM** | A patient asks "aaj koi slot hai?" and books 11:30 AM with Dr. Priya. The event appears in her calendar. |
| **10:00 AM–2:00 PM** | Patients ask about fees, parking and directions, and the assistant answers. The front desk focuses on patients in the clinic. |
| **12:40 PM** | Someone writes "bahut dard ho raha hai, sujan bhi hai". They get emergency guidance, staff get a 🙋 Telegram alert, and the front desk calls them back. |
| **1:05 PM** | The patient was seen. Staff send `/resume 91xxxxxxxxxx`. |
| **4:30 PM** | A patient cancels tomorrow's appointment. The slot is free again and the calendar event disappears. |
| **6:00 PM** | Reminders go out to everyone booked for tomorrow. Replies of "1" mark appointments as confirmed. |
| **11:20 PM** | A parent sends a voice note asking for a braces consultation for their child. The assistant books Dr. Mehta for Thursday 5 PM, while the clinic is closed. |

---

## 10. Scope: what it does and does not do

### Included
- One clinic, any number of doctors, each with their own working hours and Google Calendar.
- Questions answered **only** from the clinic's own information (editable in the dashboard).
- Booking, rescheduling (same doctor) and cancelling, with confirmation before every change.
- English, Hindi (Devanagari) and Hinglish, by text or voice note.
- Reminders the evening before, with one-tap confirmation.
- Sundays, holidays and staff-blocked dates treated as closed.
- Emergency detection, human handoff, and staff replies from the clinic number.
- Telegram alerts and a daily summary.
- A web dashboard to view and edit everything.
- Remembers the recent conversation (about the last 12 messages), so patients don't repeat themselves.

### Not included (by design)
- **Medical advice of any kind:** no diagnosis, medicines, dosages or "is this serious?".
- **Reading images, X-rays or documents:** the assistant asks the patient to type or speak instead.
- **Payments or deposits:** not built in (possible as an add-on).
- **Phone calls:** WhatsApp only.
- **Two-way calendar sync:** the calendar is a copy. Blocking time in Google Calendar does not block bookings; use holidays or working hours instead.
- **Group chats or broadcasts/marketing messages:** one-to-one patient conversations only.
- **Moving a booking to a different doctor during a reschedule:** the patient cancels and books again, or staff edit it in the dashboard.
- **Bookings less than 30 minutes ahead,** which keeps the front desk from being surprised.

### Possible add-ons
Multiple clinic branches on one system · a shared staff inbox (e.g. Chatwoot) instead of `/reply` · UPI deposit links for expensive treatments · automatic "we missed you, rebook?" messages after no-shows · post-visit feedback and Google review requests · reports on bookings, response times and handoff rates.

---

## 11. Safety, privacy and reliability

- **The official WhatsApp Business platform (Meta).** No unofficial apps or hacks that could get the clinic's number banned.
- **Minimal data:** the patient's name, WhatsApp number, appointments and recent messages, used only to manage appointments. Patients are told this on their first message, and **STOP** turns off reminders.
- **Patients only see their own bookings,** matched by their WhatsApp number.
- **Double booking is impossible.** Even if two patients tap the same slot at the same second, only one gets it; the other is told it was just taken and offered alternatives.
- **Repeated deliveries are handled.** WhatsApp sometimes delivers the same message twice, and the assistant processes it only once.
- **When something fails,** the patient gets "Sorry, something went wrong — our staff will reply shortly." and staff get a 🚨 Telegram alert. Failed steps are retried automatically before that.
- **The dashboard is password-protected,** and every edit is logged.
- **All times are Indian Standard Time.**

---

## 12. What you need to go live

| Item | Notes |
|---|---|
| **A phone number for the clinic's WhatsApp** | It must not be active on the regular WhatsApp app. Meta's "coexistence" option can keep an existing WhatsApp Business app number. |
| **Meta Business account + verification** | Business documents (GST or registration). Verification raises messaging limits and can take a few days to two weeks. |
| **An approved reminder template** | Submitted once; approval usually takes minutes to hours. |
| **Google account** for the calendar(s) | One calendar per doctor is optional. |
| **Telegram** | A group for staff alerts. |
| **Clinic information** | Timings, doctors, fees, services, address, parking, insurance policy and emergency message, all editable later in the dashboard. |
| **Staff numbers** | Which WhatsApp numbers may use staff commands (managed later in the dashboard). |

**Running costs** depend mostly on volume. WhatsApp replies to patients are free within 24 hours of the patient's last message (up to Meta's monthly free limit), and reminders cost roughly ₹0.12–0.15 each in India. The AI uses one of OpenAI's lowest-cost models, which costs a few paise per conversation. Hosting is a small cloud server.

---

## 13. Frequently asked questions

**Does the assistant pretend to be a human?**
No. It acts as the clinic's receptionist and hands over to real staff whenever needed. Clinics can mention it's an automated assistant in the greeting if they prefer.

**What if a patient asks something that isn't in the FAQ?**
It says it doesn't know and offers to connect them with staff. It never guesses.

**Can patients still call the clinic?**
Yes. The assistant shares the clinic's phone number whenever it's useful.

**What happens if the internet or the AI service goes down?**
The patient receives an apology and staff are alerted on Telegram. Nothing already booked is lost.

**Can we change what the assistant says?**
Yes. Update the FAQ and clinic information in the dashboard, or edit the assistant's instructions on the Bot prompt page. Changes apply from the next message.

**How do we stop the assistant for one patient?**
In the dashboard, open **Conversations → Pause bot**. Their messages then go to staff on Telegram until someone clicks **Resume bot** or sends `/resume`.

**Will it message patients at night?**
Only in reply to them, and reminders go out at 6 PM. It never sends marketing messages.

**Can it handle many patients at once?**
Yes. Each conversation is handled independently, and the booking system prevents clashes.

**Which languages does it support?**
English, Hindi and Hinglish (Hindi written in English letters), by text or voice. Other languages can be added.

---

*Technical details: [README](README.md) · [Architecture](docs/architecture.md) · [Setup](docs/setup.md)*

*Sunrise Dental Clinic and all names, numbers and appointments in this guide are fictional examples.*
