-module(waggle_ffi).
-export([write_entry/5, read_entries/1, list_dir/1, decode_term/1,
         new_id/0, now_ms/0, monotonic_ms/0, id_text/1, coerce/1,
         put_cleanup_hook/1, get_cleanup_hook/0, run_quietly/1,
         log_to_stderr/0, exit_shutdown/0, shutdown/1, rescue/1]).

%% ---------------------------------------------------------------- frames
%%
%% A log file is a run of frames: a 4-byte length, then that many bytes.
%%
%% waggle 0.3 frames hold "wgl3", a CRC32 of the rest, then the envelope:
%%   <<"wgl3", Crc:32, At:64/signed, N:64, IdLen:32, Id/binary, Event/binary>>
%% where Event is whatever the codec made of the event.
%%
%% waggle 0.2 frames hold term_to_binary(Event), which always starts with the
%% byte 131, so the two kinds can share a file: a 0.2 log that a 0.3 run
%% appends to reads back whole.

-define(MAGIC, "wgl3").

%% Append one frame and sync it to disk before returning.
write_entry(Path, Id, At, N, Event) ->
    Body = <<At:64/signed, N:64, (byte_size(Id)):32, Id/binary, Event/binary>>,
    Payload = <<?MAGIC, (erlang:crc32(Body)):32, Body/binary>>,
    Frame = [<<(byte_size(Payload)):32>>, Payload],
    try
        ok = ok_or_throw(filelib:ensure_dir(Path)),
        {ok, F} = ok_or_throw(file:open(Path, [append, raw, binary])),
        try
            ok = ok_or_throw(file:write(F, Frame)),
            ok = ok_or_throw(file:datasync(F))
        after
            file:close(F)
        end,
        {ok, nil}
    catch
        throw:{file_error, Reason} -> {error, describe(Reason)}
    end.

ok_or_throw(ok) -> ok;
ok_or_throw({ok, _} = Ok) -> Ok;
ok_or_throw({error, Reason}) -> throw({file_error, Reason}).

%% Every frame in the file, oldest first, as
%%   {v3, Id, At, N, EventBytes} | {v2, Term} | {corrupt, Offset}
%% A missing file is an empty log. A frame cut short at the end (the machine
%% stopped mid-write) is left out: that event was never acknowledged. Bytes
%% that aren't a frame are reported once as `corrupt`, and reading carries on
%% at the next good frame after them.
read_entries(Path) ->
    case file:read_file(Path) of
        {ok, Bin} -> {ok, frames(Bin, 0, [])};
        {error, enoent} -> {ok, []};
        {error, Reason} -> {error, describe(Reason)}
    end.

frames(Bin, Offset, Acc) ->
    case Bin of
        <<>> ->
            lists:reverse(Acc);
        <<Size:32, Payload:Size/binary, Rest/binary>> ->
            case entry(Payload) of
                {ok, Entry} -> frames(Rest, Offset + 4 + Size, [Entry | Acc]);
                error -> resync(Bin, Offset, Acc)
            end;
        _ ->
            %% Too short for its length: a torn write at the end, unless good
            %% frames follow, in which case the length itself is damaged.
            resync(Bin, Offset, Acc)
    end.

%% Look for the next good 0.3 frame after a bad one. None: the bad bytes run
%% to the end of the file, a write cut short, and are dropped.
resync(Bin, Offset, Acc) ->
    case next_frame(Bin, 1) of
        {ok, Skip} ->
            <<_:Skip/binary, Rest/binary>> = Bin,
            frames(Rest, Offset + Skip, [{corrupt, Offset} | Acc]);
        none ->
            lists:reverse(Acc)
    end.

next_frame(Bin, From) when From + 4 >= byte_size(Bin) -> none;
next_frame(Bin, From) ->
    Scope = {From + 4, byte_size(Bin) - From - 4},
    case binary:match(Bin, <<?MAGIC>>, [{scope, Scope}]) of
        nomatch ->
            none;
        {Magic, _} ->
            Start = Magic - 4,
            <<_:Start/binary, Candidate/binary>> = Bin,
            case Candidate of
                <<Size:32, Payload:Size/binary, _/binary>> ->
                    case entry(Payload) of
                        {ok, {v3, _, _, _, _}} -> {ok, Start};
                        _ -> next_frame(Bin, Start + 1)
                    end;
                _ ->
                    next_frame(Bin, Start + 1)
            end
    end.

entry(<<?MAGIC, Crc:32, Body/binary>>) ->
    case erlang:crc32(Body) of
        Crc ->
            case Body of
                <<At:64/signed, N:64, IdLen:32, Id:IdLen/binary, Event/binary>> ->
                    {ok, {v3, Id, At, N, Event}};
                _ ->
                    error
            end;
        _ ->
            error
    end;
entry(<<131, _/binary>> = Payload) ->
    %% The term must fill the frame: a frame cut short, followed by the next
    %% one, can start with a term that decodes from fewer bytes.
    Size = byte_size(Payload),
    try binary_to_term(Payload, [used]) of
        {Term, Size} -> {ok, {v2, Term}};
        _ -> error
    catch
        _:_ -> error
    end;
entry(_) ->
    error.

%% The file names in a folder. A missing folder has none.
list_dir(Dir) ->
    case file:list_dir(Dir) of
        {ok, Names} -> {ok, [unicode:characters_to_binary(N) || N <- Names]};
        {error, enoent} -> {ok, []};
        {error, Reason} -> {error, describe(Reason)}
    end.

decode_term(Bin) ->
    try binary_to_term(Bin) of
        Term -> {ok, Term}
    catch
        _:_ -> {error, <<"not an Erlang term">>}
    end.

describe(Reason) ->
    unicode:characters_to_binary(file:format_error(Reason)).

%% ---------------------------------------------------------------- ids

%% 26 characters of Crockford base32 over 130 bits: the time in ms (48 bits),
%% a counter that only grows within this VM (32 bits), random bits (48) and
%% two zero bits. Ids made later sort after ids made earlier: to the
%% millisecond across VMs, and exactly within one.
new_id() ->
    Ms = erlang:system_time(millisecond),
    Count = erlang:unique_integer([positive, monotonic]) band 16#FFFFFFFF,
    Random = rand:uniform(1 bsl 48) - 1,
    base32(<<Ms:48, Count:32, Random:48, 0:2>>, <<>>).

base32(<<>>, Acc) -> Acc;
base32(<<C:5, Rest/bitstring>>, Acc) ->
    base32(Rest, <<Acc/binary, (element(C + 1, alphabet()))>>).

alphabet() ->
    list_to_tuple("0123456789ABCDEFGHJKMNPQRSTVWXYZ").

now_ms() ->
    erlang:system_time(millisecond).

monotonic_ms() ->
    erlang:monotonic_time(millisecond).

%% A hive id as text: a string as it is, anything else as Gleam prints it.
id_text(Id) when is_binary(Id) -> Id;
id_text(Id) -> 'gleam@string':inspect(Id).

coerce(X) -> X.

%% ---------------------------------------------------------------- work

%% Work started by background, race and gather keeps a hook in its process
%% dictionary, so defer_cleanup can reach the process that watches it.
put_cleanup_hook(Hook) ->
    put(waggle_cleanup_hook, Hook),
    nil.

get_cleanup_hook() ->
    case get(waggle_cleanup_hook) of
        undefined -> {error, nil};
        Hook -> {ok, Hook}
    end.

%% A cleanup that crashes must not take the watcher down with it.
run_quietly(F) ->
    try F() catch _:_ -> nil end,
    nil.

%% Call F, turning any exception or exit into {error, Description}.
rescue(F) ->
    try {ok, F()}
    catch Class:Reason -> {error, unicode:characters_to_binary(
                                    io_lib:format("~p: ~p", [Class, Reason]))}
    end.

%% Stop the calling process with reason shutdown, which takes linked
%% processes (and a supervisor whose parent it is) down with it.
exit_shutdown() ->
    exit(shutdown).

%% Send Pid an exit signal with reason shutdown, the way a parent stops a
%% supervisor: no crash report.
shutdown(Pid) ->
    exit(Pid, shutdown),
    nil.

%% ---------------------------------------------------------------- logging

%% Under -noshell the default logger handler writes to stdout. Move it to
%% stderr, keeping its level, filters and formatter. Does nothing once the
%% handler already writes to stderr, so calling it twice is harmless.
%% (waggle/serve calls this one too.)
log_to_stderr() ->
    case logger:get_handler_config(default) of
        {ok, #{config := #{type := standard_error}}} ->
            nil;
        {ok, Config} ->
            _ = logger:remove_handler(default),
            Keep = maps:with([level, filters, filter_default, formatter],
                             Config),
            _ = logger:add_handler(default, logger_std_h,
                                   Keep#{config => #{type => standard_error}}),
            nil;
        _ ->
            nil
    end.
