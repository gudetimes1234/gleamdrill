-- Stores a new personal API token by the SHA-256 of its secret, answering
-- with its row. created_at is epoch seconds.
insert into api_tokens (user_id, name, scope, token_hash)
values ($1, $2, $3, $4)
returning id, name, scope,
       extract(epoch from created_at)::float8 as created_at,
       extract(epoch from last_used_at)::float8 as "last_used_at?"
