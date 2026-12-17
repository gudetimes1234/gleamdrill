-module(waggle_ffi).
-export([append_frame/2, read_frames/1, put_cleanup_hook/1, get_cleanup_hook/0,
         run_quietly/1, log_to_stderr/0, exit_shutdown/0, rescue/1]).

%% Each event is stored as a 4-byte length and its term_to_binary bytes.
%% The file is synced before the call returns, so an appended event survives
%% the whole machine stopping, not only the process.
append_frame(Path, Term) ->
    ok = filelib:ensure_dir(Path),
    Bin = term_to_binary(Term),
    {ok, F} = file:open(Path, [append, raw, binary]),
    try
        ok = file:write(F, [<<(byte_size(Bin)):32>>, Bin]),
        ok = file:datasync(F)
    after
        file:close(F)
    end,
    nil.

%% A missing file is an empty log. A frame cut short at the end (the machine
%% stopped mid-write) is ignored: that event was never acknowledged.
read_frames(Path) ->
    case file:read_file(Path) of
        {ok, Bin} -> frames(Bin, []);
        {error, enoent} -> []
    end.

frames(<<Size:32, Bin:Size/binary, Rest/binary>>, Acc) ->
    frames(Rest, [binary_to_term(Bin) | Acc]);
frames(_, Acc) ->
    lists:reverse(Acc).

%% Work started by background_with and race_with keeps a hook in its process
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

%% Under -noshell the default logger handler writes to stdout. Move it to
%% stderr, keeping its level, filters and formatter.
log_to_stderr() ->
    case logger:get_handler_config(default) of
        {ok, Config} ->
            _ = logger:remove_handler(default),
            Keep = maps:with([level, filters, filter_default, formatter], Config),
            _ = logger:add_handler(default, logger_std_h,
                                   Keep#{config => #{type => standard_error}}),
            nil;
        _ ->
            nil
    end.
