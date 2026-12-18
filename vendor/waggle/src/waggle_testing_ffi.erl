-module(waggle_testing_ffi).
-export([cwd/0, os_pid/0, system_time_ms/0, monotonic_ms/0, unique/0,
         make_fresh_dir/1, rescue/1]).

cwd() ->
    {ok, Dir} = file:get_cwd(),
    unicode:characters_to_binary(Dir).

os_pid() ->
    list_to_binary(os:getpid()).

system_time_ms() ->
    erlang:system_time(millisecond).

monotonic_ms() ->
    erlang:monotonic_time(millisecond).

unique() ->
    erlang:unique_integer([positive]).

%% Dir, empty: whatever was there is removed first.
make_fresh_dir(Dir) ->
    D = unicode:characters_to_list(Dir),
    _ = file:del_dir_r(D),
    case filelib:ensure_path(D) of
        ok -> {ok, nil};
        {error, Reason} ->
            {error, unicode:characters_to_binary(io_lib:format("~0p", [Reason]))}
    end.

%% F(), with any exception or exit turned into {error, Description}.
rescue(F) ->
    try {ok, F()}
    catch Class:Reason ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p: ~0p", [Class, Reason]))}
    end.
