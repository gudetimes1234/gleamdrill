-module(coachd_ffi).
-export([setup_io/0, get_line/0, put_line/1, log/1, halt/1, rescue/1,
         encode_dynamic/1, unique/0, my_notes/1, run_command/4, now_ms/0,
         stop_judge/2]).

%% stdin and stdout carry the protocol as UTF-8 binaries. Logger reports
%% (a run crashing, the supervisor restarting it) would go to stdout by
%% default and break the protocol, so the default handler moves to stderr.
setup_io() ->
    ok = io:setopts(standard_io, [binary, {encoding, unicode}]),
    _ = io:setopts(standard_error, [{encoding, unicode}]),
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

%% One line from stdin without its line ending, or {error, nil} at the end.
%% Blocks only the calling process.
get_line() ->
    case io:get_line(standard_io, "") of
        eof -> {error, nil};
        {error, _} -> {error, nil};
        Line when is_binary(Line) -> {ok, string:trim(Line, trailing, "\r\n")};
        Line when is_list(Line) ->
            {ok, string:trim(unicode:characters_to_binary(Line), trailing, "\r\n")}
    end.

%% One line to stdout. io:put_chars returns once the io server has it, so
%% lines from different processes never interleave.
put_line(Line) ->
    ok = io:put_chars(standard_io, [Line, $\n]),
    nil.

log(Text) ->
    _ = io:put_chars(standard_error, [<<"coachd: ">>, Text, $\n]),
    nil.

halt(Status) ->
    erlang:halt(Status).

%% Run F, turning any exception or exit into {error, Description}.
rescue(F) ->
    try {ok, F()}
    catch Class:Reason ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p: ~0p", [Class, Reason]))}
    end.

%% A decoded JSON value (as gleam_json leaves it: OTP json terms) back to
%% JSON text.
encode_dynamic(Term) ->
    iolist_to_binary(json:encode(Term)).

unique() ->
    erlang:unique_integer([positive, monotonic]).

%% The "## My notes" section of a memory page: from the heading (at the start
%% of a line) to the end of the file, byte for byte.
my_notes(<<"## My notes", _/binary>> = Bin) ->
    Bin;
my_notes(Bin) ->
    case binary:match(Bin, <<"\n## My notes">>) of
        {Pos, _} -> binary:part(Bin, Pos + 1, byte_size(Bin) - Pos - 1);
        nomatch -> <<"## My notes\n">>
    end.

now_ms() ->
    erlang:system_time(millisecond).

%% Run Program with Args in Cwd and collect its stdout until it exits, or
%% until TimeoutMs have passed: then the process (and its direct children)
%% are killed. stderr is not captured: it goes to the daemon's stderr, which
%% is a log. The child's stdin is a pipe nothing is written to.
%% -> {ok, {ExitStatus, Stdout}} | {error, Reason}
run_command(Program, Args, Cwd, TimeoutMs) ->
    case os:find_executable(binary_to_list(Program)) of
        false ->
            {error, <<"not found: ", Program/binary>>};
        Exe ->
            try open_port({spawn_executable, Exe},
                          [{args, Args}, {cd, Cwd}, binary, exit_status,
                           stream, use_stdio, hide]) of
                Port ->
                    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
                    collect(Port, Deadline, [])
            catch
                _:Reason ->
                    {error, unicode:characters_to_binary(
                              io_lib:format("couldn't start: ~0p", [Reason]))}
            end
    end.

collect(Port, Deadline, Acc) ->
    Left = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, Data}} ->
            collect(Port, Deadline, [Data | Acc]);
        {Port, {exit_status, Status}} ->
            {ok, {Status, iolist_to_binary(lists:reverse(Acc))}};
        %% stop_judge/2: the daemon is quitting.
        {coachd_stop, From, Ref} ->
            kill_port(Port),
            From ! {coachd_stopped, Ref},
            {error, <<"stopped">>}
    after Left ->
        kill_port(Port),
        {error, <<"timed out">>}
    end.

kill_port(Port) ->
    case erlang:port_info(Port, os_pid) of
        {os_pid, OsPid} ->
            P = integer_to_list(OsPid),
            _ = os:cmd("pkill -KILL -P " ++ P ++ " 2>/dev/null; kill -KILL " ++ P ++ " 2>/dev/null"),
            ok;
        _ ->
            ok
    end,
    try port_close(Port) catch _:_ -> ok end,
    drop(Port).

%% Drop anything the port sent before it closed.
drop(Port) ->
    receive {Port, _} -> drop(Port) after 0 -> ok end.

%% Stop a judge process running run_command (its child and the child's
%% children are killed) and wait until it has exited, up to TimeoutMs; then
%% kill it outright. A judge that hasn't reached run_command yet finds the
%% stop message waiting there.
stop_judge(Pid, TimeoutMs) ->
    Ref = erlang:monitor(process, Pid),
    Pid ! {coachd_stop, self(), Ref},
    receive
        {'DOWN', Ref, process, Pid, _} -> ok
    after TimeoutMs ->
        exit(Pid, kill),
        receive {'DOWN', Ref, process, Pid, _} -> ok after 1000 -> ok end
    end,
    receive {coachd_stopped, Ref} -> ok after 0 -> ok end,
    nil.
