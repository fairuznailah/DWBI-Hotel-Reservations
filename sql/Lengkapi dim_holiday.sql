INSERT INTO dim_holiday
  (holiday_key, holiday_date, is_holiday_any, holiday_country_count,
   paid_holiday_country_count, holiday_countries, holiday_country_codes, holiday_names)
SELECT d.date_key, d.full_date, 0, 0, 0, 'None', 'None', 'None'
FROM dim_date d
WHERE d.date_key NOT IN (SELECT holiday_key FROM dim_holiday);