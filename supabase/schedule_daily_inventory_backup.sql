create extension if not exists pg_cron;
select cron.schedule('packaging2027-daily-backup','10 17 * * *','select private.capture_inventory_backup();');
