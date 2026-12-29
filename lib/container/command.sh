#!/bin/bash -e

# The command line that bash -c runs in the container: a single argument is a command line of its own (with pipes,
# redirections or variables), several arguments are quoted so that each reaches the command unchanged
containerCommandLine()
{
  local commandLine

  if [[ "$#" -eq 0 ]]; then
    return 0
  fi

  if [[ "$#" -eq 1 ]]; then
    printf '%s' "${1}"
    return 0
  fi

  printf -v commandLine '%q ' "$@"
  printf '%s' "${commandLine% }"
}

# shellcheck disable=SC2034
typeset -fx containerCommandLine

containerCommand()
{
  local containerName="${1}"
  local command="${2}"
  local interactive="${3:-0}"
  local userName="${4}"
  local workDir="${5}"
  local flags="-t"

  if [[ "${interactive}" == 1 ]]; then
    flags+="i"
  fi

  if [[ $(containerRunning "${containerName}") == 1 ]]; then
    if [[ -z "${userName}" ]] || [[ "${userName}" == "none" ]]; then
      if [[ -z "${workDir}" ]] || [[ "${workDir}" == "none" ]]; then
        echo "Executing command in container: ${containerName}: $(logMask "${command}")"
        docker exec "${flags}" "${containerName}" bash -c "${command}"
      else
        echo "Executing command with work dir: ${workDir} in container: ${containerName}: $(logMask "${command}")"
        docker exec "${flags}" -w "${workDir}" "${containerName}" bash -c "${command}"
      fi
    else
      if [[ -z "${workDir}" ]] || [[ "${workDir}" == "none" ]]; then
        echo "Executing command with user: ${userName} in container: ${containerName}: $(logMask "${command}")"
        docker exec "${flags}" -u "${userName}" "${containerName}" bash -c "${command}"
      else
        echo "Executing command with user: ${userName} and work dir: ${workDir} in container: ${containerName}: $(logMask "${command}")"
        docker exec "${flags}" -u "${userName}" -w "${workDir}" "${containerName}" bash -c "${command}"
      fi
    fi
  else
    >&2 echo "Container not running: ${containerName}"
    exit 1
  fi
}

# shellcheck disable=SC2034
typeset -fx containerCommand

containerCommandQuiet()
{
  local containerName="${1}"
  local command="${2}"
  local interactive="${3:-0}"
  local userName="${4}"
  local workDir="${5}"

  if [[ $(containerRunning "${containerName}") == 1 ]]; then
    if [[ -z "${userName}" ]] || [[ "${userName}" == "none" ]]; then
      if [[ -z "${workDir}" ]] || [[ "${workDir}" == "none" ]]; then
        if [[ "${interactive}" == 1 ]]; then
          docker exec -it "${containerName}" bash -c "${command}"
        else
          docker exec "${containerName}" bash -c "${command}"
        fi
      else
        if [[ "${interactive}" == 1 ]]; then
          docker exec -it -w "${workDir}" "${containerName}" bash -c "${command}"
        else
          docker exec -w "${workDir}" "${containerName}" bash -c "${command}"
        fi
      fi
    else
      if [[ -z "${workDir}" ]] || [[ "${workDir}" == "none" ]]; then
        if [[ "${interactive}" == 1 ]]; then
          docker exec -it -u "${userName}" "${containerName}" bash -c "${command}"
        else
          docker exec -u "${userName}" "${containerName}" bash -c "${command}"
        fi
      else
        if [[ "${interactive}" == 1 ]]; then
          docker exec -it -u "${userName}" -w "${workDir}" "${containerName}" bash -c "${command}"
        else
          docker exec -u "${userName}" -w "${workDir}" "${containerName}" bash -c "${command}"
        fi
      fi
    fi
  else
    >&2 echo "Container not running: ${containerName}"
    exit 1
  fi
}

# shellcheck disable=SC2034
typeset -fx containerCommandQuiet
