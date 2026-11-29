#!/bin/bash -e

# shellcheck disable=SC2154

# Shared by the actions cmd, cmdq, cmdi and cmdiq, which set commandInteractive and commandQuiet (0 or 1) and source this
# file with the arguments of the action:
#
#   ads cmd <server> [--user <user>] [--workDir <path>] -- <command> [<argument>...]
#   ads cmd <server> [<user>] "<command line>"          (older form without --)
#
# After --, one argument is a command line (with pipes or variables), several arguments are passed on unchanged, also
# options like --version. Without --, Anodosys reads options in the command as its own, so only commands without
# options work there.

if [[ -z "${anodosysAppPath}" ]]; then
  >&2 echo "No anodosys app path defined"
  exit 1
fi

# the name of the action
shift

if [[ -z "${1}" ]]; then
  >&2 echo "No server name specified"
  exit 1
fi

serverName="${1}"
shift

# --user and --workDir are options, the user can also be the first argument after the server name
userName="${prepareParameters["user"]}"
commandArguments=()

if [[ "${anodosysCommandSeparator}" == 1 ]]; then
  if [[ "$#" -gt 1 ]]; then
    >&2 echo "Unexpected arguments before --: $*, the user is given with --user and the command after --"
    exit 1
  fi
  if [[ "$#" -eq 1 ]] && [[ -z "${userName}" ]]; then
    userName="${1}"
  fi
  commandArguments=( "${anodosysCommandArguments[@]}" )
else
  # older form: <user> <command...> with at least two arguments, a single argument is the command
  if [[ -z "${userName}" ]] && [[ "$#" -gt 1 ]]; then
    userName="${1}"
    shift
  fi
  commandArguments=( "$@" )
fi

if [[ -z "${userName}" ]]; then
  userName="none"
elif [[ "${userName}" == "me" ]]; then
  userName="${USER}"
fi

# --command "<command line>" as before
if [[ -n "${prepareParameters["command"]}" ]]; then
  commandArguments=( "${prepareParameters["command"]}" )
fi

if [[ "${#commandArguments[@]}" -eq 0 ]]; then
  >&2 echo "No command specified, example: ads ${action} ${serverName} --user www-data -- ls -la"
  exit 1
fi

commandOptions=( -s "${serverName}" -u "${userName}" )

if [[ -n "${prepareParameters["workDir"]}" ]]; then
  commandOptions+=( -w "${prepareParameters["workDir"]}" )
fi

if [[ "${commandInteractive}" == 1 ]]; then
  commandOptions+=( -i )
fi

if [[ "${commandQuiet}" == 1 ]]; then
  commandOptions+=( -q )
fi

"${anodosysAppPath}/server/container/command.sh" "${commandOptions[@]}" -- "${commandArguments[@]}"
