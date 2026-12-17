-module(coachd_ffi).
-export([setup_io/0, get_line/0, put_line/1, log/1, halt/1, rescue/1,
         encode_dynamic/1, unique/0, my_notes/1, find_my_notes/1,
         local_date/1, run_command/4, now_ms/0,
         start_command/3, wait_command/1, kill_tree/1, plain_arguments/0,
         on_path/1]).

%% stdin and stdout carry the protocol as UTF-8 binaries. (Logger reports go
%% to stderr through waggle.log_to_stderr.)
setup_io() ->
    ok = io:setopts(standard_io, [binary, {encoding, unicode}]),
    _ = io:setopts(standard_error, [{encoding, unicode}]),
    nil.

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
my_notes(Bin) ->
    case find_my_notes(Bin) of
        {ok, Notes} -> Notes;
        {error, nil} -> <<"## My notes\n">>
    end.

%% The same, or {error, nil} if the file has no such section.
find_my_notes(<<"## My notes", _/binary>> = Bin) ->
    {ok, Bin};
find_my_notes(Bin) ->
    case binary:match(Bin, <<"\n## My notes">>) of
        {Pos, _} -> {ok, binary:part(Bin, Pos + 1, byte_size(Bin) - Pos - 1)};
        nomatch -> {error, nil}
    end.

%% The local calendar date of a unix time in milliseconds: {Y, M, D}.
local_date(Ms) ->
    {Date, _Time} = calendar:system_time_to_local_time(Ms, millisecond),
    Date.

now_ms() ->
    erlang:system_time(millisecond).

%% Start Program with Args in Cwd. Its stdout comes to the calling process
%% (wait_command/1); stderr is not captured: it goes to the daemon's stderr,
%% which is a log. Its stdin is a pipe nothing is written to.
%% -> {ok, {Port, OsPid}} | {error, Reason}
start_command(Program, Args, Cwd) ->
    case os:find_executable(binary_to_list(Program)) of
        false ->
            {error, <<"not found: ", Program/binary>>};
        Exe ->
            try open_port({spawn_executable, Exe},
                          [{args, Args}, {cd, Cwd}, binary, exit_status,
                           stream, use_stdio, hide]) of
                Port ->
                    {os_pid, OsPid} = erlang:port_info(Port, os_pid),
                    {ok, {Port, OsPid}}
            catch
                _:Reason ->
                    {error, unicode:characters_to_binary(
                              io_lib:format("couldn't start: ~0p", [Reason]))}
            end
    end.

%% Its stdout until it exits. -> {ExitStatus, Stdout}
wait_command(Port) ->
    wait_command(Port, []).

wait_command(Port, Acc) ->
    receive
        {Port, {data, Data}} -> wait_command(Port, [Data | Acc]);
        {Port, {exit_status, Status}} ->
            {Status, iolist_to_binary(lists:reverse(Acc))}
    end.

%% Kill OsPid and every process under it: each is stopped first, so it
%% can't start another while its children are found, then killed.
kill_tree(OsPid) ->
    P = integer_to_list(OsPid),
    _ = os:cmd("kt() { kill -STOP \"$1\" 2>/dev/null; "
               "for c in $(pgrep -P \"$1\"); do kt \"$c\"; done; "
               "kill -KILL \"$1\" 2>/dev/null; }; kt " ++ P),
    nil.

%% Run Program with Args in Cwd and collect its stdout until it exits, or
%% until TimeoutMs have passed: then it and everything under it is killed.
%% (The tests use it.) -> {ok, {ExitStatus, Stdout}} | {error, Reason}
run_command(Program, Args, Cwd, TimeoutMs) ->
    case start_command(Program, Args, Cwd) of
        {error, Reason} -> {error, Reason};
        {ok, {Port, OsPid}} ->
            Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
            collect(Port, OsPid, Deadline, [])
    end.

collect(Port, OsPid, Deadline, Acc) ->
    Left = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, Data}} ->
            collect(Port, OsPid, Deadline, [Data | Acc]);
        {Port, {exit_status, Status}} ->
            {ok, {Status, iolist_to_binary(lists:reverse(Acc))}}
    after Left ->
        kill_tree(OsPid),
        try port_close(Port) catch _:_ -> ok end,
        drop(Port),
        {error, <<"timed out">>}
    end.

%% Drop anything the port sent before it closed.
drop(Port) ->
    receive {Port, _} -> drop(Port) after 0 -> ok end.

%% The arguments after `-extra` on erl's command line (entrypoint.sh run's
%% arguments), as binaries.
plain_arguments() ->
    [unicode:characters_to_binary(A) || A <- init:get_plain_arguments()].

%% Whether Program is found on PATH.
on_path(Program) ->
    os:find_executable(binary_to_list(Program)) =/= false.
