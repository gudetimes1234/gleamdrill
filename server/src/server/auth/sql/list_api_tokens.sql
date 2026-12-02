-- A user's personal API tokens, newest first. Times are epoch seconds; a
-- token never used has no last_used_at.
select id, name, scope,
       extract(epoch from created_at)::float8 as created_at,
       extract(epoch from last_used_at)::float8 as "last_used_at?"
  from api_tokens
 where user_id = $1
 order by created_at desc, id
