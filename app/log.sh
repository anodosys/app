#!/bin/bash -e

logPrefix=
logFile=
# process ids of the log pipelines of this process, waited for by logClose
logProcessIds=()
# set to the log file once a pipeline without terminal writes it, so that child processes do not write it again
logFileCaptured="${logFileCaptured:-}"

# a log file larger than this (in bytes) is rotated when the next run of the system starts
logMaxSize=10485760


logName()
{
  if [[ $(hash ts >/dev/null 2>&1 && echo "yes" || echo "no") == "yes" ]]; then
    # every system writes into its own log file, named after the first part of the prefix (the system name)
    if [[ -n "${anodosysUserVarLogPath}" ]] && [[ -n "${1}" ]]; then
      logFile="${anodosysUserVarLogPath}/${1}.log"
    fi
    logPrefix="[${1}]"
    shift
    while [[ "$#" -gt 0 ]]; do
      logPrefix+=" [${1}]"
      shift
    done
    logDisable
    logEnable
  fi
}

# shellcheck disable=SC2034
typeset -fx logName

# Names of options and variables with secret values, compared without case. The Composer user belongs to them, because
# it is the public half of a key pair (repo.magento.com).
logSecretNames="password|passwd|passphrase|[_-]pass|[_-]pwd|secret|token|credential"
logSecretNames+="|(api|crypt|encryption|private|public|access|auth)[_-]?key|composer[_-]?user"
export logSecretNames

# Prints a command line with *** in place of passwords, keys and tokens: logMask <text>
logMask()
{
  local name="[[:alnum:]_.-]*(${logSecretNames})[[:alnum:]_.-]*"
  # a word of the shell, also with quoted parts or escaped characters
  local word="(\\\\.|\"([^\"\\\\]|\\\\.)*\"|'[^']*'|[^[:space:]\\\\\"'])+"
  local filter

  # 1. options: --password value, --password=value, -databasePassword value
  # 2. variables: MYSQL_PASSWORD=value
  # 3. JSON: "password": "value"
  # 4. user and password in a URL
  # 5. HTTP header with a login
  # 6. password attached to -p of the MySQL and MariaDB clients
  # 7. user:password of curl
  # 8. Composer logins: http-basic.<host> user password
  filter="s/(^|[[:space:]\"'])(--?${name})([[:space:]]+|=)${word}/\\1\\2\\5***/Ig"
  filter+=";s/(^|[^[:alnum:]_.-])(${name})=${word}/\\1\\2=***/Ig"
  filter+=";s/(\"${name}\"[[:space:]]*:[[:space:]]*)\"([^\"\\\\]|\\\\.)*\"/\\1\"***\"/Ig"
  filter+=";s#(://)[^/@[:space:]]+@#\\1***@#g"
  filter+=";s/(authorization:[[:space:]]*[[:alpha:]]+[[:space:]]+)[^[:space:]\"']+/\\1***/Ig"
  filter+=";/(mysql|mariadb)/s/([[:space:]]-p)${word}/\\1***/g"
  filter+=";/curl/s/([[:space:]](-u|--user)[[:space:]]*)${word}/\\1***/g"
  filter+=";s/(http-basic\.[^[:space:]]+[[:space:]]+)${word}[[:space:]]+${word}/\\1*** ***/g"

  printf '%s\n' "${1}" | sed -E "${filter}"
}

# shellcheck disable=SC2034
typeset -fx logMask

# Prints the parameters of a script in one line with *** in place of passwords, keys and tokens. Knows where a value
# starts and ends, so that values with spaces are hidden completely: logMaskParameters <parameters...>
logMaskParameters()
{
  local parameter
  local secret=0
  local masked=()
  local option="^(--?[[:alnum:]_.-]*(${logSecretNames})[[:alnum:]_.-]*)(.*)$"

  for parameter in "$@"; do
    if [[ "${parameter,,}" =~ ${option} ]]; then
      # as value of the option before, it is hidden, but the parameter after it could be a secret as well
      if [[ "${secret}" == 1 ]]; then
        masked+=( "***" )
      elif [[ -z "${BASH_REMATCH[4]}" ]]; then
        masked+=( "${parameter}" )
        secret=1
      else
        # option and value in one parameter: "--password value" or "--password=value"
        masked+=( "${parameter:0:${#BASH_REMATCH[1]}} ***" )
      fi
    elif [[ "${secret}" == 1 ]]; then
      masked+=( "***" )
      secret=0
    else
      masked+=( "${parameter}" )
    fi
  done

  logMask "${masked[*]}"
}

# shellcheck disable=SC2034
typeset -fx logMaskParameters

logStart()
{
  local systemLogFile

  if [[ -z "${anodosysUserVarLogPath}" ]] || [[ -z "${1}" ]]; then
    return 0
  fi

  systemLogFile="${anodosysUserVarLogPath}/${1}.log"
  shift

  if [[ -f "${systemLogFile}" ]] && [[ $(stat -c %s "${systemLogFile}") -gt "${logMaxSize}" ]]; then
    mv -f "${systemLogFile}" "${systemLogFile}.1"
  fi

  printf '\n===== %s | %s | %s =====\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(logMaskParameters "$@")" "$(pwd)" >> "${systemLogFile}"
}

# shellcheck disable=SC2034
typeset -fx logStart

logDisable()
{
  if sh -c ": >/dev/tty" >/dev/null 2>/dev/null; then
    exec >/dev/tty
    exec 2>/dev/tty
  fi
}

# shellcheck disable=SC2034
typeset -fx logDisable

logEnable()
{
  local writeLogFile=0
  local esc=$'\e'
  local cr=$'\r'
  local bel=$'\a'
  local logFileFilter

  # sed script that turns terminal output into plain log file lines:
  # 1. remove color codes
  # 2. remove trailing carriage returns (output of docker exec -t ends with \r\n)
  # 3. collapse progress output to its last state: keep the [system] [server] prefix and the text after the last
  #    carriage return, cursor to line start (ESC[G, ESC[1G) or clear line (ESC[2K)
  # 4. remove all other control sequences (cursor movement, ESC[K, cursor visibility, ...)
  # 5. remove window title sequences (ESC]...BEL)
  # 6. remove remaining carriage returns
  logFileFilter="s/${esc}\[[0-9;]*m//g"
  logFileFilter+=";s/${cr}+\$//"
  logFileFilter+=";s/^((\[[^]]*\] )*).*(${cr}|${esc}\[[01]?G|${esc}\[2K)/\1/"
  logFileFilter+=";s/${esc}\[[0-9;?]*[A-Za-z]//g"
  logFileFilter+=";s/${esc}\][^${bel}]*${bel}//g"
  logFileFilter+=";s/${cr}//g"

  if [[ -n "${logFile}" ]]; then
    if sh -c ": >/dev/tty" >/dev/null 2>/dev/null; then
      # with a terminal, every process writes its own output to the terminal and therefore also to the log file
      writeLogFile=1
    elif [[ "${logFileCaptured}" != "${logFile}" ]]; then
      # without a terminal, the output of child processes passes through this pipeline, so only the outermost one
      # writes to the log file
      writeLogFile=1
      logFileCaptured="${logFile}"
      export logFileCaptured
    fi
  fi

  if [[ "${writeLogFile}" == 1 ]]; then
    # the terminal gets colored output, the log file the same lines without control codes
    exec > >(ts "${logPrefix}" | tee >(sed -E -u "${logFileFilter}" >> "${logFile}") | sed $'s,.*,\e[0;37m&\e[m,')
    logProcessIds+=("$!")
    exec 2> >(ts "${logPrefix}" | tee >(sed -E -u "${logFileFilter}" >> "${logFile}") | sed $'s,.*,\e[1;31m&\e[m,' >&2)
    logProcessIds+=("$!")
  else
    exec > >(ts "${logPrefix}" | sed $'s,.*,\e[0;37m&\e[m,')
    logProcessIds+=("$!")
    exec 2> >(ts "${logPrefix}" | sed $'s,.*,\e[1;31m&\e[m,' >&2)
    logProcessIds+=("$!")
  fi
}

# shellcheck disable=SC2034
typeset -fx logEnable

# Closes the output of this process and waits until the log pipelines have written everything, so that no output
# appears after the prompt of the calling shell. Bash does not wait for process substitutions on its own. Waits at
# most five seconds, in case a background process still holds the pipeline open.
logClose()
{
  local processId
  local attempt

  exec >&- 2>&-
  for processId in "${logProcessIds[@]}"; do
    for (( attempt = 0; attempt < 100; attempt++ )); do
      kill -0 "${processId}" 2>/dev/null || break
      sleep 0.05
    done
  done
  logProcessIds=()
}

# shellcheck disable=SC2034
typeset -fx logClose
