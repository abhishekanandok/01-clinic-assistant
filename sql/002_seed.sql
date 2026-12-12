-- 002_seed.sql — fictional demo clinic "Sunrise Dental Clinic". Idempotent.
-- To give each doctor their own Google Calendar, replace 'primary' with that calendar's ID
-- (Google Calendar → Settings → the calendar → "Calendar ID").

INSERT INTO clinic (id, name, address, maps_url, phone, timezone, faq_markdown, emergency_text)
VALUES (
  1,
  'Sunrise Dental Clinic',
  '2nd Floor, 14 Lake View Road, Indiranagar, Bengaluru 560038 (above Green Leaf Pharmacy)',
  'https://maps.google.com/?q=12.9719,77.6412',
  '+91 80 4000 1234',
  'Asia/Kolkata',
$faq$
## Timings
- Monday to Saturday: 10:00 AM – 2:00 PM and 5:00 PM – 8:00 PM
- Sunday: closed
- Appointments are 30 minutes. Walk-ins are seen only if a slot is free.

## Doctors
- Dr. Priya Sharma, BDS, MDS: general and cosmetic dentistry (cleaning, fillings, root canal, whitening)
- Dr. Arjun Mehta, BDS, MDS: orthodontics (braces, clear aligners) and kids' dentistry

## Fees (INR)
- Consultation: ₹500 (free if you go ahead with treatment the same day)
- Scaling and polishing (teeth cleaning): ₹1,500
- Tooth-coloured filling: from ₹1,200 per tooth
- Root canal treatment: from ₹6,000 per tooth (crown extra)
- Tooth extraction: from ₹1,000
- Teeth whitening: ₹8,000
- Braces: from ₹35,000; clear aligners: from ₹90,000 (EMI available)
- Kids' check-up: ₹400

## Payment
- Cash, UPI, all major cards. No-cost EMI on treatments above ₹10,000.

## Insurance
- We do not offer cashless insurance. We give a detailed bill and treatment notes so you can claim reimbursement from your insurer.

## Address and parking
- 2nd Floor, 14 Lake View Road, Indiranagar, Bengaluru 560038 (above Green Leaf Pharmacy)
- Free parking for 4 cars in the building basement; two-wheeler parking at the front. Lift available.
- Nearest metro: Indiranagar (about 8 minutes' walk).

## Good to know
- Please arrive 10 minutes early and bring any previous X-rays or prescriptions.
- Reschedule or cancel at least 2 hours before your appointment.
$faq$,
  'This needs urgent attention. If it is a medical emergency, call 108 or 112 now. Otherwise please call the clinic on +91 80 4000 1234 or come in straight away. Our staff will contact you shortly.'
)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name, address = EXCLUDED.address, maps_url = EXCLUDED.maps_url,
  phone = EXCLUDED.phone, timezone = EXCLUDED.timezone,
  faq_markdown = EXCLUDED.faq_markdown, emergency_text = EXCLUDED.emergency_text;

INSERT INTO doctor (id, clinic_id, name, specialty, google_calendar_id, active) VALUES
  (1, 1, 'Dr. Priya Sharma', 'General & Cosmetic Dentist', 'primary', true),
  (2, 1, 'Dr. Arjun Mehta',  'Orthodontist & Kids Dentist', 'primary', true)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name, specialty = EXCLUDED.specialty, active = EXCLUDED.active;
-- google_calendar_id is deliberately not overwritten on re-seed, so your own calendar IDs survive.

DELETE FROM working_hours WHERE doctor_id IN (1, 2);
INSERT INTO working_hours (doctor_id, weekday, start_time, end_time, slot_minutes)
SELECT d, wd, s, e, 30
FROM unnest(ARRAY[1, 2]) AS d,
     generate_series(1, 6) AS wd,                                   -- Mon..Sat
     (VALUES ('10:00'::time, '14:00'::time), ('17:00', '20:00')) AS t(s, e);

INSERT INTO holiday (clinic_id, date, reason) VALUES
  (1, '2026-12-25', 'Christmas')
ON CONFLICT (clinic_id, date) DO NOTHING;

SELECT setval('clinic_id_seq',  (SELECT max(id) FROM clinic));
SELECT setval('doctor_id_seq',  (SELECT max(id) FROM doctor));
