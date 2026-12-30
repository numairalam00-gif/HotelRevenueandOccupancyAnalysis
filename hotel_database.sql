DROP VIEW IF EXISTS hotel_report;
DROP TABLE IF EXISTS booking_log, payments, booking_services, services, bookings, guests, rooms CASCADE;

CREATE TABLE rooms (
  id           SERIAL PRIMARY KEY,
  room_type    VARCHAR(30) NOT NULL,
  nightly_rate NUMERIC NOT NULL CHECK (nightly_rate > 0),
  capacity     INT NOT NULL CHECK (capacity > 0)
);

CREATE TABLE guests (
  id            SERIAL PRIMARY KEY,
  full_name     VARCHAR(60) NOT NULL,
  country       VARCHAR(30) NOT NULL,
  identity_type VARCHAR(15) NOT NULL CHECK (identity_type IN ('CNIC','Passport'))
);

CREATE TABLE services (
  id           SERIAL PRIMARY KEY,
  service_name VARCHAR(40) NOT NULL,
  price        NUMERIC NOT NULL CHECK (price > 0)
);

CREATE TABLE bookings (
  id         SERIAL PRIMARY KEY,
  guest_id   INT NOT NULL REFERENCES guests(id),
  room_id    INT NOT NULL REFERENCES rooms(id),
  channel    VARCHAR(20) NOT NULL,
  nights     INT NOT NULL CHECK (nights > 0),
  total_bill NUMERIC NOT NULL CHECK (total_bill > 0),
  status     VARCHAR(15) NOT NULL CHECK (status IN ('confirmed','cancelled'))
);

CREATE TABLE booking_services (
  id         SERIAL PRIMARY KEY,
  booking_id INT NOT NULL REFERENCES bookings(id),
  service_id INT NOT NULL REFERENCES services(id),
  quantity   INT NOT NULL CHECK (quantity > 0)
);

CREATE TABLE payments (
  id             SERIAL PRIMARY KEY,
  booking_id     INT NOT NULL REFERENCES bookings(id),
  amount_paid    NUMERIC NOT NULL CHECK (amount_paid > 0),
  payment_method VARCHAR(20) NOT NULL CHECK (payment_method IN ('Card','Cash','Bank Transfer')),
  paid_at        TIMESTAMP DEFAULT NOW()
);

CREATE TABLE booking_log (
  id         SERIAL PRIMARY KEY,
  booking_id INT REFERENCES bookings(id),
  logged_at  TIMESTAMP DEFAULT NOW()
);

CREATE OR REPLACE FUNCTION log_booking() RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO booking_log(booking_id) VALUES (NEW.id);
  RETURN NEW;
END; $$ LANGUAGE plpgsql;

CREATE TRIGGER booking_added AFTER INSERT ON bookings
FOR EACH ROW EXECUTE FUNCTION log_booking();

CREATE VIEW hotel_report AS
SELECT r.room_type, COUNT(*) AS bookings_confirmed, SUM(b.total_bill) AS revenue
FROM bookings b JOIN rooms r ON b.room_id = r.id
WHERE b.status = 'confirmed'
GROUP BY r.room_type;

CREATE INDEX idx_bookings_room ON bookings(room_id);
CREATE INDEX idx_bookings_guest ON bookings(guest_id);

INSERT INTO rooms(room_type, nightly_rate, capacity) VALUES
 ('Standard', 8000, 2),
 ('Deluxe', 14000, 3),
 ('Suite', 24000, 4);

INSERT INTO guests(full_name, country, identity_type) VALUES
 ('Ali Raza', 'Pakistan', 'CNIC'),
 ('Sara Khan', 'Pakistan', 'CNIC'),
 ('Bilal Ahmed', 'Pakistan', 'CNIC'),
 ('Usman Tariq', 'Pakistan', 'CNIC');

INSERT INTO services(service_name, price) VALUES
 ('Airport Shuttle', 3000),
 ('Spa & Massage', 5000),
 ('Breakfast Buffet', 1500);

INSERT INTO bookings(guest_id, room_id, channel, nights, total_bill, status) VALUES
 (1, 1, 'Booking.com', 2, 16000, 'confirmed'),
 (2, 2, 'Direct', 3, 42000, 'cancelled'),
 (3, 3, 'Agoda', 2, 48000, 'confirmed'),
 (4, 1, 'Walk-In', 1, 8000, 'confirmed'),
 (1, 2, 'Booking.com', 2, 28000, 'confirmed'),
 (3, 3, 'Direct', 1, 24000, 'cancelled');

INSERT INTO booking_services(booking_id, service_id, quantity) VALUES
 (1, 3, 2),
 (3, 1, 1),
 (3, 2, 1),
 (5, 3, 2);

INSERT INTO payments(booking_id, amount_paid, payment_method) VALUES
 (1, 19000, 'Card'),
 (3, 56000, 'Card'),
 (4, 8000, 'Cash'),
 (5, 31000, 'Bank Transfer');

SELECT * FROM hotel_report ORDER BY revenue DESC;
SELECT * FROM booking_log;

SELECT b.id, g.full_name, r.room_type, b.channel, b.nights, b.total_bill, b.status
FROM bookings b
JOIN guests g ON b.guest_id = g.id
JOIN rooms r ON b.room_id = r.id
ORDER BY b.total_bill DESC;

SELECT r.room_type,
       SUM(CASE WHEN b.status = 'confirmed' THEN 1 ELSE 0 END) AS confirmed,
       SUM(CASE WHEN b.status = 'cancelled' THEN 1 ELSE 0 END) AS cancelled
FROM rooms r LEFT JOIN bookings b ON b.room_id = r.id
GROUP BY r.room_type ORDER BY confirmed DESC;

SELECT channel, COUNT(*) AS bookings, SUM(total_bill) AS total_value
FROM bookings GROUP BY channel ORDER BY total_value DESC;

SELECT id, channel, total_bill FROM bookings
WHERE total_bill > (SELECT AVG(total_bill) FROM bookings)
ORDER BY total_bill DESC;

SELECT room_type, revenue FROM hotel_report
ORDER BY revenue DESC, bookings_confirmed DESC LIMIT 1;

SELECT ROUND(100.0 * SUM(CASE WHEN status = 'confirmed' THEN 1 ELSE 0 END) / COUNT(*), 1) AS confirm_rate_percent
FROM bookings;

SELECT s.service_name, SUM(bs.quantity) AS times_used, SUM(bs.quantity * s.price) AS service_revenue
FROM booking_services bs
JOIN services s ON bs.service_id = s.id
GROUP BY s.service_name ORDER BY service_revenue DESC;

SELECT payment_method, COUNT(*) AS transactions, SUM(amount_paid) AS total_collected
FROM payments GROUP BY payment_method ORDER BY total_collected DESC;

DROP TABLE IF EXISTS fact_bookings, dim_guest, dim_room, dim_channel, dim_date CASCADE;

CREATE TABLE dim_guest (
  guest_key     SERIAL PRIMARY KEY,
  full_name     VARCHAR(60) NOT NULL,
  country       VARCHAR(30) DEFAULT 'Pakistan',
  identity_type VARCHAR(15) DEFAULT 'CNIC'
);

CREATE TABLE dim_room (
  room_key     SERIAL PRIMARY KEY,
  room_type    VARCHAR(30) NOT NULL,
  nightly_rate NUMERIC NOT NULL,
  capacity     INT NOT NULL
);

CREATE TABLE dim_channel (
  channel_key  SERIAL PRIMARY KEY,
  channel_name VARCHAR(20) NOT NULL
);

CREATE TABLE dim_date (
  date_key   SERIAL PRIMARY KEY,
  full_date  DATE NOT NULL,
  month_name VARCHAR(20) NOT NULL,
  year_num   INT NOT NULL
);

CREATE TABLE fact_bookings (
  booking_id  SERIAL PRIMARY KEY,
  guest_key   INT REFERENCES dim_guest(guest_key),
  room_key    INT REFERENCES dim_room(room_key),
  channel_key INT REFERENCES dim_channel(channel_key),
  date_key    INT REFERENCES dim_date(date_key),
  nights      INT NOT NULL CHECK (nights > 0),
  total_bill  NUMERIC NOT NULL CHECK (total_bill >= 0),
  status      VARCHAR(15) NOT NULL
);

INSERT INTO dim_guest(full_name) VALUES
 ('Ali Raza'), ('Sara Khan'), ('Bilal Ahmed'), ('Usman Tariq');

INSERT INTO dim_room(room_type, nightly_rate, capacity) VALUES
 ('Standard', 8000, 2), ('Deluxe', 14000, 3), ('Suite', 24000, 4);

INSERT INTO dim_channel(channel_name) VALUES
 ('Direct'), ('Agoda'), ('Booking.com'), ('Walk-In');

INSERT INTO dim_date(full_date, month_name, year_num) VALUES
 ('2026-12-01', 'December', 2026),
 ('2026-12-05', 'December', 2026),
 ('2026-12-10', 'December', 2026);

INSERT INTO fact_bookings(guest_key, room_key, channel_key, date_key, nights, total_bill, status) VALUES
 (1, 1, 3, 1, 2, 16000, 'confirmed'),
 (2, 2, 1, 1, 3, 42000, 'cancelled'),
 (3, 3, 2, 2, 2, 48000, 'confirmed'),
 (4, 1, 4, 2, 1,  8000, 'confirmed'),
 (1, 2, 3, 3, 2, 28000, 'confirmed'),
 (3, 3, 1, 3, 1, 24000, 'cancelled');

SELECT r.room_type, COUNT(*) AS confirmed_bookings, SUM(f.total_bill) AS revenue
FROM fact_bookings f
JOIN dim_room r ON f.room_key = r.room_key
WHERE f.status = 'confirmed'
GROUP BY r.room_type
ORDER BY revenue DESC;

SELECT c.channel_name, COUNT(*) AS bookings, SUM(f.total_bill) AS total_value
FROM fact_bookings f
JOIN dim_channel c ON f.channel_key = c.channel_key
GROUP BY c.channel_name
ORDER BY total_value DESC;
