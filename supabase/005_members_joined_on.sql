-- Optional authoritative membership date; existing rows remain unchanged.
ALTER TABLE public.members ADD COLUMN IF NOT EXISTS joined_on date;
