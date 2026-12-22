%% SPDX-License-Identifier: Apache-2.0
%% Adapted from Erlang/OTP's OTP-20537 regression cases for the standalone port.
-module(odbc_param_limit_SUITE).
-compile(export_all).

-include("../src/odbc_internal.hrl").

all() ->
    [max_length_cap, max_length_cap_all_string_types, at_cap_passes_validation,
     invalid_max_length, value_exceeds_max_length, describe_roundtrip_sentinel,
     param_query_too_large].

%% Calling self as a gen_server yields connection_closed only after validation.
query(Type, Max, Values) ->
    odbc:param_query(self(), "INSERT", [{{Type, Max}, Values}]).

max_length_cap(_) ->
    Over = ?MAX_PARAM_STRING_LEN + 1,
    {error, {max_length_too_large, sql_varchar, Over, ?MAX_PARAM_STRING_LEN}} =
        odbc:param_query(self(), "INSERT", [{{sql_varchar, Over}, in, [null]}], infinity),
    ok.

max_length_cap_all_string_types(_) ->
    Over = ?MAX_PARAM_STRING_LEN + 1,
    lists:foreach(
      fun(Type) ->
          {error, {max_length_too_large, Type, Over, ?MAX_PARAM_STRING_LEN}} =
              query(Type, Over, [<<>>])
      end, [sql_char, sql_varchar, sql_longvarchar, sql_wchar, sql_wvarchar, sql_wlongvarchar]).

at_cap_passes_validation(_) ->
    {error, connection_closed} = query(sql_varchar, ?MAX_PARAM_STRING_LEN, ["ok"]),
    {error, connection_closed} = query(sql_longvarchar, 0, [null, <<>>]),
    {error, connection_closed} = query(sql_wvarchar, 2, [<<0:32>>]),
    ok.

invalid_max_length(_) ->
    {error, {invalid_max_length, sql_char, -1}} = query(sql_char, -1, [<<>>]),
    {error, {invalid_max_length, sql_char, foo}} = query(sql_char, foo, [<<>>]),
    ok.

value_exceeds_max_length(_) ->
    {error, {value_exceeds_max_length, sql_varchar, 5, 7}} =
        query(sql_varchar, 5, ["toolong"]),
    {error, {value_exceeds_max_length, sql_longvarchar, 2, 3}} =
        query(sql_longvarchar, 2, [null, <<"ab">>, <<"abc">>]),
    {error, {value_exceeds_max_length, sql_wvarchar, 2, 6}} =
        query(sql_wvarchar, 2, [<<0:48>>]),
    ok.

describe_roundtrip_sentinel(_) ->
    %% SQL Server reports these widths for VARCHAR(MAX) and NVARCHAR(MAX).
    lists:foreach(
      fun({Type, Width}) ->
          {error, {max_length_too_large, Type, Width, ?MAX_PARAM_STRING_LEN}} =
              query(Type, Width, [<<>>])
      end, [{sql_varchar, 16#7fffffff}, {sql_wvarchar, 16#3fffffff}]).

param_query_too_large(_) ->
    %% Reuse a binary as filler in a column that needs no string conversion.
    %% Check an oversized request before testing the exact wire boundary.
    Limit = ?MAX_ODBC_MSG_SIZE,
    Block = binary:copy(<<0>>, 1 bsl 20),
    Blocks = lists:duplicate(2048, Block),
    {error, {param_query_too_large, Size, Limit}} =
        odbc:param_query(self(), "INSERT", [{sql_integer, Blocks}], infinity),
    Term = {"INSERT" ++ [0], length(Blocks), [{?USER_INT, ?IN, [256 | Blocks]}]},
    Size = erlang:external_size(Term) + 2,
    Last = binary:part(Block, 0, byte_size(Block) - (Size - Limit - 1)),
    Boundary = Limit + 1,
    {error, {param_query_too_large, Boundary, Limit}} =
        odbc:param_query(self(), "INSERT", [{sql_integer, [Last | tl(Blocks)]}]),
    ok.
