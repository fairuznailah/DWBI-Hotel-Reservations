-- =====================================================================
-- Star Schema: Data Warehouse Reservasi Hotel (Kelompok 10)
-- RDBMS : PostgreSQL (untuk MySQL: ganti SERIAL -> INT AUTO_INCREMENT)
-- Grain : 1 baris fakta = 1 reservasi (Booking_ID)
-- Sumber: Hotel_Reservations.csv (utama) + Public_Holidays_2017_2018.csv (pendukung)
-- =====================================================================

DROP TABLE IF EXISTS fact_reservation;
DROP TABLE IF EXISTS dim_date;
DROP TABLE IF EXISTS dim_holiday;
DROP TABLE IF EXISTS dim_room_type;
DROP TABLE IF EXISTS dim_meal_plan;
DROP TABLE IF EXISTS dim_market_segment;
DROP TABLE IF EXISTS dim_guest_profile;
DROP TABLE IF EXISTS dim_booking_status;

-- ---------------------------------------------------------------------
-- DIMENSI
-- ---------------------------------------------------------------------

-- Atribut kalender murni. date_key berformat YYYYMMDD (2017-01-01 s.d. 2018-12-31).
CREATE TABLE dim_date (
    date_key     INT         PRIMARY KEY,
    full_date    DATE        NOT NULL UNIQUE,
    day          SMALLINT    NOT NULL,
    month        SMALLINT    NOT NULL,
    month_name   VARCHAR(15) NOT NULL,
    quarter      SMALLINT    NOT NULL,
    year         SMALLINT    NOT NULL,
    day_name     VARCHAR(15) NOT NULL,
    is_weekend   SMALLINT    NOT NULL CHECK (is_weekend IN (0,1))
);

-- Dimensi data pendukung (Public Holidays). 1 baris per tanggal (730 baris),
-- hasil agregasi semua baris libur pada tanggal tersebut. holiday_key = YYYYMMDD.
-- Tanggal tanpa libur tetap punya baris (is_holiday_any = 0, teks = 'None').
-- Pemetaan kolom sumber:
--   date                 -> holiday_date
--   countryOrRegion      -> holiday_countries
--   countryRegionCode    -> holiday_country_codes, holiday_country_count
--   holidayName / normalizeHolidayName -> holiday_names
--   isPaidTimeOff        -> paid_holiday_country_count
CREATE TABLE dim_holiday (
    holiday_key                INT      PRIMARY KEY,
    holiday_date               DATE     NOT NULL UNIQUE,
    is_holiday_any             SMALLINT NOT NULL DEFAULT 0 CHECK (is_holiday_any IN (0,1)),
    holiday_country_count      SMALLINT NOT NULL DEFAULT 0,
    paid_holiday_country_count SMALLINT NOT NULL DEFAULT 0,
    holiday_countries          TEXT     NOT NULL DEFAULT 'None',
    holiday_country_codes      TEXT     NOT NULL DEFAULT 'None',
    holiday_names              TEXT     NOT NULL DEFAULT 'None'
);

CREATE TABLE dim_room_type (
    room_type_key   SERIAL      PRIMARY KEY,
    room_type_name  VARCHAR(20) NOT NULL UNIQUE   -- Room_Type 1 .. Room_Type 7
);

CREATE TABLE dim_meal_plan (
    meal_plan_key   SERIAL      PRIMARY KEY,
    meal_plan_name  VARCHAR(20) NOT NULL UNIQUE   -- Meal Plan 1/2/3, Not Selected
);

CREATE TABLE dim_market_segment (
    market_segment_key   SERIAL      PRIMARY KEY,
    market_segment_name  VARCHAR(20) NOT NULL UNIQUE  -- Online, Offline, Corporate, Aviation, Complementary
);

-- guest_type: New Guest / Repeat Guest / Repeat Guest with Cancellation History
CREATE TABLE dim_guest_profile (
    guest_profile_key           SERIAL      PRIMARY KEY,
    repeated_guest              SMALLINT    NOT NULL CHECK (repeated_guest IN (0,1)),
    prev_cancellations          SMALLINT    NOT NULL,
    prev_bookings_not_canceled  SMALLINT    NOT NULL,
    guest_type                  VARCHAR(50) NOT NULL,
    UNIQUE (repeated_guest, prev_cancellations, prev_bookings_not_canceled)
);

CREATE TABLE dim_booking_status (
    booking_status_key  SERIAL      PRIMARY KEY,
    booking_status      VARCHAR(20) NOT NULL UNIQUE  -- Canceled / Not_Canceled
);

-- ---------------------------------------------------------------------
-- FAKTA
-- ---------------------------------------------------------------------
CREATE TABLE fact_reservation (
    reservation_key            SERIAL        PRIMARY KEY,
    booking_id                 VARCHAR(20)   NOT NULL UNIQUE,   -- degenerate dimension

    date_key                   INT           NOT NULL REFERENCES dim_date(date_key),
    holiday_key                INT           NOT NULL REFERENCES dim_holiday(holiday_key),
    room_type_key              INT           NOT NULL REFERENCES dim_room_type(room_type_key),
    meal_plan_key              INT           NOT NULL REFERENCES dim_meal_plan(meal_plan_key),
    market_segment_key         INT           NOT NULL REFERENCES dim_market_segment(market_segment_key),
    guest_profile_key          INT           NOT NULL REFERENCES dim_guest_profile(guest_profile_key),
    booking_status_key         INT           NOT NULL REFERENCES dim_booking_status(booking_status_key),

    -- measures dari sumber
    no_of_adults               SMALLINT      NOT NULL,
    no_of_children             SMALLINT      NOT NULL,
    no_of_weekend_nights       SMALLINT      NOT NULL,
    no_of_week_nights          SMALLINT      NOT NULL,
    lead_time                  INT           NOT NULL,
    required_car_parking_space SMALLINT      NOT NULL,
    no_of_special_requests     SMALLINT      NOT NULL,
    avg_price_per_room         NUMERIC(10,2) NOT NULL,          -- non-additive

    -- measures turunan (dihitung di ETL)
    total_guests               SMALLINT      NOT NULL,          -- adults + children
    total_nights               SMALLINT      NOT NULL,          -- weekend + week nights
    booking_value              NUMERIC(12,2) NOT NULL,          -- avg_price_per_room * total_nights
    estimated_room_revenue     NUMERIC(12,2) NOT NULL,          -- booking_value jika Not_Canceled, else 0
    canceled_booking_value     NUMERIC(12,2) NOT NULL,          -- booking_value jika Canceled, else 0
    is_canceled                SMALLINT      NOT NULL CHECK (is_canceled IN (0,1)),

    -- hasil data mining (NULL saat load awal, diisi setelah model dijalankan)
    predicted_cancel_prob      NUMERIC(5,4),                    -- probabilitas batal 0..1
    predicted_is_canceled      SMALLINT CHECK (predicted_is_canceled IN (0,1)),
    predicted_revenue_at_risk  NUMERIC(12,2)                    -- booking_value * predicted_cancel_prob
);

CREATE INDEX ix_fact_date    ON fact_reservation(date_key);
CREATE INDEX ix_fact_holiday ON fact_reservation(holiday_key);
CREATE INDEX ix_fact_room    ON fact_reservation(room_type_key);
CREATE INDEX ix_fact_meal    ON fact_reservation(meal_plan_key);
CREATE INDEX ix_fact_segment ON fact_reservation(market_segment_key);
CREATE INDEX ix_fact_guest   ON fact_reservation(guest_profile_key);
CREATE INDEX ix_fact_status  ON fact_reservation(booking_status_key);

-- ---------------------------------------------------------------------
-- Contoh rumus KPI (untuk dashboard / validasi)
-- ---------------------------------------------------------------------
-- 1. Estimated Room Revenue   : SUM(estimated_room_revenue)
-- 2. ADR                      : SUM(estimated_room_revenue) / NULLIF(SUM(CASE WHEN is_canceled=0 THEN total_nights END),0)
-- 3. Average Booking Value    : AVG(booking_value) FILTER (WHERE is_canceled = 0)
-- 4. Booking Cancellation Rate: SUM(is_canceled)::numeric / COUNT(*)
-- 5. Revenue at Risk Rate     : SUM(canceled_booking_value) / SUM(booking_value)
-- 6. Predicted Revenue at Risk Rate: SUM(predicted_revenue_at_risk) / SUM(booking_value)
