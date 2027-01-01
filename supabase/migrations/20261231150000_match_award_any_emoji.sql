-- A cheer for the man of the match takes any emoji, not only the first six.
--
-- The app now opens every emoji there is, with the six still offered first.
-- The column stays what it was, one emoji and nothing else: words belong in the
-- note, which has its own limit and is shown as words.
--
-- One emoji can be several characters: a picture with the selector that colours
-- it or a skin tone, a few pictures joined into one, the two letters of a flag,
-- the digit of a keycap. The longest in Unicode 16 is ten, so sixteen leaves
-- room for those to come.

alter table public.match_award_cheers
  drop constraint if exists match_award_cheers_emoji_check;

do $$
declare
  picture constant text :=
    '[\u00A9\u00AE\u203C\u2049\u2122\u2139\u2194-\u2199\u21A9\u21AA\u231A-\u23FF\u24C2\u25AA-\u27BF'
    || '\u2934\u2935\u2B05-\u2B55\u3030\u303D\u3297\u3299'
    || '\U0001F004-\U0001F1E5\U0001F200-\U0001F3FA\U0001F400-\U0001FAFF]'
    || '[\uFE0F\U0001F3FB-\U0001F3FF]?';
begin
  execute format(
    'alter table public.match_award_cheers
       add constraint match_award_cheers_emoji_check
       check (char_length(emoji) <= 16 and emoji ~ %L)',
    '^('
    || picture || '(\u200D' || picture || ')*'          -- 🔥, ❤️‍🔥
    || '|\U0001F3F4[\U000E0061-\U000E007F]+'            -- 🏴󠁧󠁢󠁥󠁮󠁧󠁿, a flag spelled out
    || '|[\U0001F1E6-\U0001F1FF]{2}'                    -- 🇸🇦
    || '|[0-9#*]\uFE0F?\u20E3'                          -- 1️⃣
    || ')$');
end $$;
