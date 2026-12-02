-- Resolves a personal API token's hash to its user and scope, stamping
-- last_used_at in the same statement. A revoked token matches nothing.
with touched as (
  update api_tokens
     set last_used_at = now()
   where token_hash = $1
  returning user_id, scope
)
select u.id, u.email, t.scope
  from users u
  join touched t on t.user_id = u.id
