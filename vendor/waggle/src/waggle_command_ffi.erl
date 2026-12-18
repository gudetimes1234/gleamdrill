-module(waggle_command_ffi).
-export([find_program/2, check_dir/1, check_file/1, start/5, finish/2,
         abandon/1, kill_tree/1, kill_group/1, kill_all/1, make_temp_dir/1,
         guard_dir/1, release/1, remove_dir/1, run_then/2, to_utf8/1]).

%% Every command runs through this fixed line. It is never built from user
%% text: the stdin file, the stderr file, the program and its arguments
%% arrive as positional parameters, so nothing the caller passes is parsed by
%% the shell. It exists because an Erlang port can't close a child's stdin
%% without closing the whole port, so stdin has to be a file (or /dev/null)
%% set up before the program starts. `exec` replaces the shell, so the
%% port's OS process is the program itself and its exit status is the
%% program's.
-define(WRAPPER, "in=$1; err=$2; shift 2; exec \"$@\" <\"$in\" 2>\"$err\"").

%% ---------------------------------------------------------------- checks

%% The executable for Program: a bare name is looked up on PATH, a name with
%% a slash is taken relative to Cwd. -> {ok, AbsPath} | {error, nil}
find_program(Program, Cwd) ->
    P = unicode:characters_to_list(Program),
    case lists:member($/, P) of
        true ->
            Abs = filename:absname(P, unicode:characters_to_list(Cwd)),
            case filelib:is_regular(Abs) of
                true -> {ok, unicode:characters_to_binary(Abs)};
                false -> {error, nil}
            end;
        false ->
            case os:find_executable(P) of
                false -> {error, nil};
                Exe -> {ok, unicode:characters_to_binary(Exe)}
            end
    end.

%% Dir as an absolute path, if it is a directory. -> {ok, Abs} | {error, nil}
check_dir(Dir) ->
    Abs = filename:absname(unicode:characters_to_list(Dir)),
    case filelib:is_dir(Abs) of
        true -> {ok, unicode:characters_to_binary(Abs)};
        false -> {error, nil}
    end.

%% Path as an absolute path (relative to Cwd), if it is a readable file.
check_file({Path, Cwd}) ->
    Abs = filename:absname(unicode:characters_to_list(Path),
                           unicode:characters_to_list(Cwd)),
    case file:open(Abs, [read, raw]) of
        {ok, F} ->
            _ = file:close(F),
            {ok, unicode:characters_to_binary(Abs)};
        {error, _} ->
            {error, nil}
    end.

%% ---------------------------------------------------------------- running

%% Start Exe with Args in Cwd. Stdin is {text, Bin}, {file, AbsPath} or
%% no_input. Scratch is a private folder for the stdin and stderr files; it is
%% removed when the command is finished or abandoned, or when the calling
%% process dies.
%%
%% A guard process watches the caller: if the caller dies before the
%% command is finished (killed, crashed, a hive run restarted), the guard
%% kills the program's whole process tree and removes Scratch.
%%
%% -> {ok, Handle} | {error, Reason}
start(Exe, Args, Cwd, Stdin, Scratch) ->
    ScratchL = unicode:characters_to_list(Scratch),
    ErrPath = filename:join(ScratchL, "stderr"),
    case stdin_path(Stdin, ScratchL) of
        {error, Reason} ->
            remove_dir(Scratch),
            {error, Reason};
        {ok, InPath} ->
            Done = atomics:new(1, []),
            Guard = spawn_guard(self(), Done, Scratch),
            try open_port({spawn_executable, "/bin/sh"},
                          [{args, ["-c", ?WRAPPER, "waggle-command", InPath,
                                   ErrPath, Exe | Args]},
                           {cd, Cwd}, binary, exit_status, stream, use_stdio,
                           hide]) of
                Port ->
                    %% Not linked: a caller that traps exits gets no stray
                    %% 'EXIT' message from it.
                    true = unlink(Port),
                    {os_pid, OsPid} = erlang:port_info(Port, os_pid),
                    Guard ! {os_pid, OsPid},
                    {ok, {command, Port, OsPid, Done, Scratch, ErrPath, Guard}}
            catch
                _:Reason ->
                    release(Guard),
                    remove_dir(Scratch),
                    {error, describe(Reason)}
            end
    end.

stdin_path(no_input, _) ->
    {ok, "/dev/null"};
stdin_path({file, Path}, _) ->
    {ok, unicode:characters_to_list(Path)};
stdin_path({text, Bin}, Scratch) ->
    Path = filename:join(Scratch, "stdin"),
    case file:write_file(Path, Bin, [raw]) of
        ok -> {ok, Path};
        {error, Reason} -> {error, describe(Reason)}
    end.

%% Wait for the command to exit, collecting its stdout, for at most
%% TimeoutMs (or forever with -1). On time, its whole tree is killed.
%% -> {exited, Status, Stdout, Stderr} | {timed_out_with, Stdout, Stderr}
finish({command, Port, OsPid, Done, Scratch, ErrPath, Guard}, TimeoutMs) ->
    Deadline = case TimeoutMs of
                   N when N < 0 -> infinity;
                   N -> erlang:monotonic_time(millisecond) + N
               end,
    Result =
        case collect(Port, Deadline, []) of
            {exited, Status, Out} ->
                mark_done(Done),
                {exited, Status, to_utf8(Out), read_text(ErrPath)};
            {timed_out, Out} ->
                kill_all(OsPid),
                mark_done(Done),
                %% Whatever it wrote before it died, then the exit.
                Rest = case collect(Port, erlang:monotonic_time(millisecond)
                                    + 2000, []) of
                           {exited, _, R} -> R;
                           {timed_out, R} -> R
                       end,
                {timed_out_with, to_utf8([Out, Rest]), read_text(ErrPath)}
        end,
    close(Port),
    release(Guard),
    remove_dir(Scratch),
    Result.

collect(Port, Deadline, Acc) ->
    Left = case Deadline of
               infinity -> infinity;
               _ -> max(0, Deadline - erlang:monotonic_time(millisecond))
           end,
    receive
        {Port, {data, Data}} ->
            collect(Port, Deadline, [Acc, Data]);
        {Port, {exit_status, Status}} ->
            {exited, Status, Acc}
    after Left ->
        {timed_out, Acc}
    end.

close(Port) ->
    try port_close(Port) catch _:_ -> ok end,
    drop(Port).

%% Drop anything the port sent before it closed.
drop(Port) ->
    receive {Port, _} -> drop(Port) after 0 -> ok end.

%% The command didn't finish (its work was cancelled or timed out): kill its
%% tree and remove its scratch folder. Does nothing once it has finished, so
%% a process id the OS has since given to another program is never killed.
abandon({command, _Port, OsPid, Done, Scratch, _ErrPath, _Guard}) ->
    settle(Done, OsPid),
    remove_dir(Scratch),
    nil.

%% Done holds 0 while the command runs, 1 while someone kills it, and 2 once
%% it is over: it exited, or the kill is done.
mark_done(Done) ->
    atomics:put(Done, 1, 2).

%% Kill the command unless it is over, and return once it is: the work's
%% cleanup and the guard can both get here when the caller is killed, and
%% the one that loses the race waits for the other's kill (5 s at most), so
%% `waggle.stop` never returns while the program still runs.
settle(Done, OsPid) ->
    case atomics:compare_exchange(Done, 1, 0, 1) of
        ok ->
            case OsPid of
                none -> ok;
                _ -> kill_all(OsPid)
            end,
            mark_done(Done);
        _ ->
            wait_settled(Done, 500)
    end.

wait_settled(_Done, 0) ->
    ok;
wait_settled(Done, Tries) ->
    case atomics:get(Done, 1) of
        2 -> ok;
        _ -> timer:sleep(10), wait_settled(Done, Tries - 1)
    end.

spawn_guard(Owner, Done, Scratch) ->
    spawn(fun() ->
                  Ref = monitor(process, Owner),
                  guard(Ref, Done, Scratch, none)
          end).

guard(Ref, Done, Scratch, OsPid) ->
    receive
        {os_pid, P} ->
            guard(Ref, Done, Scratch, P);
        release ->
            ok;
        {'DOWN', Ref, process, _, _} ->
            case OsPid of
                none -> ok;
                _ -> settle(Done, OsPid)
            end,
            remove_dir(Scratch)
    end.

release(Guard) ->
    Guard ! release,
    nil.

%% ---------------------------------------------------------------- killing

%% Kill OsPid and every process under it. Each process is stopped (SIGSTOP)
%% before its children are looked up, so it can't start another meanwhile;
%% once the whole tree is stopped, every process in it is killed (SIGKILL).
%% Children are found with `ps -A -o pid= -o ppid=`, which works on Linux
%% and macOS. A process that has already left the tree (a daemon that
%% double-forked) is not found.
kill_tree(OsPid) when is_integer(OsPid), OsPid > 1 ->
    Me = list_to_integer(os:getpid()),
    case OsPid of
        Me -> nil;
        _ ->
            signal("-STOP", [OsPid]),
            Tree = descend([OsPid], Me),
            signal("-KILL", Tree),
            nil
    end;
kill_tree(_) ->
    nil.

%% Kill every process in the process group Pgid at once (`kill -KILL --
%% -Pgid`). Each program an Erlang port starts leads a group of its own
%% (erl_child_setup calls setsid), so this reaches what it left behind: a
%% child whose parent has exited is no longer in the tree under it, but is
%% still in its group. Only a group with a member, other than this VM and
%% not this VM's own group, is signalled.
kill_group(Pgid) when is_integer(Pgid), Pgid > 1 ->
    Me = list_to_integer(os:getpid()),
    Table = ps_groups(),
    Mine = proplists:get_value(Me, Table),
    Members = [P || {P, G} <- Table, G =:= Pgid, P =/= Me],
    case Members =/= [] andalso Mine =/= Pgid of
        true -> _ = os_run("kill", ["-KILL", "--", "-" ++ integer_to_list(Pgid)]);
        false -> ok
    end,
    nil;
kill_group(_) ->
    nil.

%% The tree under OsPid, then the group it leads.
kill_all(OsPid) ->
    kill_tree(OsPid),
    kill_group(OsPid).

ps_groups() ->
    case os_run("ps", ["-A", "-o", "pid=", "-o", "pgid="]) of
        {ok, Out} -> pairs(Out);
        error -> []
    end.

descend(Known, Me) ->
    New = [P || {P, Parent} <- ps_table(),
                lists:member(Parent, Known),
                not lists:member(P, Known),
                P =/= Me, P > 1],
    case New of
        [] -> Known;
        _ ->
            signal("-STOP", New),
            descend(Known ++ New, Me)
    end.

ps_table() ->
    case os_run("ps", ["-A", "-o", "pid=", "-o", "ppid="]) of
        {ok, Out} -> pairs(Out);
        error -> []
    end.

%% Lines of two integers, as {A, B}.
pairs(Out) ->
    lists:filtermap(
      fun(Line) ->
              case string:lexemes(Line, " \t") of
                  [A, B] ->
                      try {true, {binary_to_integer(A), binary_to_integer(B)}}
                      catch _:_ -> false
                      end;
                  _ -> false
              end
      end,
      binary:split(Out, <<"\n">>, [global, trim_all])).

signal(Sig, Pids) ->
    _ = os_run("kill", [Sig | [integer_to_list(P) || P <- Pids]]),
    ok.

%% Run a helper program (ps, kill) in a process of its own, so the caller
%% never owns a port or receives its messages (a waggle watcher traps exits
%% and would take the port's 'EXIT' for a cancel). -> {ok, Stdout} | error
os_run(Name, Args) ->
    case os:find_executable(Name) of
        false -> error;
        Exe ->
            {Pid, Ref} =
                spawn_monitor(
                  fun() ->
                          Port = open_port({spawn_executable, Exe},
                                           [{args, Args}, binary, exit_status,
                                            use_stdio, stderr_to_stdout,
                                            hide]),
                          exit({done, os_collect(Port, [])})
                  end),
            receive
                {'DOWN', Ref, process, Pid, {done, Out}} -> {ok, Out};
                {'DOWN', Ref, process, Pid, _} -> error
            after 10000 ->
                exit(Pid, kill),
                receive {'DOWN', Ref, process, Pid, _} -> error end
            end
    end.

os_collect(Port, Acc) ->
    receive
        {Port, {data, D}} -> os_collect(Port, [Acc, D]);
        {Port, {exit_status, _}} -> iolist_to_binary(Acc)
    end.

%% ---------------------------------------------------------------- folders

%% A new, empty folder under the system's temp folder ($TMPDIR, else /tmp),
%% named Prefix-<OS pid>-<ms>-<n>, so two VMs or two runs never share one.
make_temp_dir(Prefix) ->
    Base = case os:getenv("TMPDIR") of
               false -> "/tmp";
               "" -> "/tmp";
               T -> T
           end,
    make_temp_dir(Base, unicode:characters_to_list(Prefix), 5).

make_temp_dir(_, _, 0) ->
    {error, <<"no free name">>};
make_temp_dir(Base, Prefix, Tries) ->
    Name = lists:flatten(
             io_lib:format("~s-~s-~b-~b",
                           [Prefix, os:getpid(),
                            erlang:system_time(millisecond),
                            erlang:unique_integer([positive])])),
    Path = filename:join(Base, Name),
    case file:make_dir(Path) of
        ok -> {ok, unicode:characters_to_binary(Path)};
        {error, eexist} -> make_temp_dir(Base, Prefix, Tries - 1);
        {error, Reason} -> {error, describe(Reason)}
    end.

%% Remove Dir when the calling process ends, whatever the reason, unless the
%% returned guard is released first.
guard_dir(Dir) ->
    Owner = self(),
    spawn(fun() ->
                  Ref = monitor(process, Owner),
                  receive
                      release -> ok;
                      {'DOWN', Ref, process, _, _} -> remove_dir(Dir)
                  end
          end).

remove_dir(Dir) ->
    _ = file:del_dir_r(unicode:characters_to_list(Dir)),
    nil.

%% F(), then After() however F ends.
run_then(F, After) ->
    try F() after After() end.

%% ---------------------------------------------------------------- text

read_text(Path) ->
    case file:read_file(Path) of
        {ok, Bin} -> to_utf8(Bin);
        {error, _} -> <<>>
    end.

%% Output as UTF-8: bytes that aren't valid UTF-8 become U+FFFD.
to_utf8(IoData) ->
    Bin = iolist_to_binary(IoData),
    case unicode:characters_to_binary(Bin) of
        Good when is_binary(Good) -> Good;
        _ -> lossy(Bin, [])
    end.

lossy(<<C/utf8, Rest/binary>>, Acc) -> lossy(Rest, [<<C/utf8>> | Acc]);
lossy(<<_, Rest/binary>>, Acc) -> lossy(Rest, [<<16#FFFD/utf8>> | Acc]);
lossy(<<>>, Acc) -> iolist_to_binary(lists:reverse(Acc)).

describe(Reason) ->
    unicode:characters_to_binary(io_lib:format("~0p", [Reason])).
