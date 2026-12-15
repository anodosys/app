#!/bin/bash -e

# marks the processes of this run, the finish trap waits only for scripts that carry it: Claude Code, for example, runs
# commands through "bash -c source .../snapshot-bash-<id>.sh ...", a top-level process of the session whose command line
# contains ".sh"; the process starts again with the marker in its environment (same process id), because forked
# subshells keep the environment the process was started with; every run gets its own, so a nested run does not wait for
# the scripts of its caller
if [[ "${anodosysRunId%%.*}" != "$$" ]]; then
  anodosysRunId="$$.${RANDOM}${RANDOM}"
  export anodosysRunId
  exec "${BASH}" -e "$0" "$@"
fi

prepareValue()
{
  local text="$*"

  text="${text#"${text%%[![:space:]]*}"}"
  text="${text%"${text##*[![:space:]]}"}"
  text=$(printf '%s' "${text}")
  text="${text%\"}"
  text="${text#\"}"
  echo -n "${text}"
}

# shellcheck disable=SC2034
typeset -fx prepareValue

finish()
{
  # must be captured first, any later command overwrites it
  local lastExitCode=$?
  local processId
  local sessionId
  local subProcessIds
  local subProcessId
  local runningProcessIds
  local runningProcessId
  local ancestorProcessIds
  local ancestorProcessId

  if [[ "${action}" != "" ]] && [[ "${action}" != "steps" ]] && [[ "${action}" != "construct" ]] && [[ "${action}" != "list" ]] && [[ "${action}" != "bash" ]] && [[ "${action}" != "cmd" ]] && [[ "${action}" != "cmdi" ]] && [[ "${action}" != "cmdiq" ]] && [[ "${action}" != "cmdq" ]] && [[ "${action}" != "config" ]] && [[ "${action}" != "copy" ]] && [[ "${action}" != "exec" ]] && [[ "${action}" != "names" ]] && [[ "${action}" != "ports" ]] && [[ "${action}" != "reset" ]] && [[ "${action}" != "status" ]] && [[ "${action}" != "step" ]] && [[ "${action}" != "volumes" ]] && [[ "${action}" != "extension" ]] && [[ "${action}" != "log" ]] && [[ "${action}" != "proxy" ]] && [[ "${action}" != "connect" ]]; then
    processId=$$
    sessionId=$(ps -o sid= -p ${processId})
    sessionId=$(prepareValue "${sessionId}")
    if [[ -n "${sessionId}" ]]; then
      # only processes at the top of the tree (no parent in the session, e.g. orphaned background steps): the pattern is
      # anchored, otherwise any process whose command line contains a digit, a space and ".sh" would match, for example
      # a pipeline element of the calling shell that waits for the output of this process
      subProcessIds=( $(ps --forest -o pid,cmd -g "${sessionId}" | tail -n +2 | grep -e "^[[:space:]]*[0-9]\+[[:space:]][^[:space:]]" | grep -e "\.sh" | awk '{print $1}') )
    else
      subProcessIds=()
    fi
    # never wait for this process or its ancestors (for example a wrapper shell whose command line contains ".sh"),
    # they cannot finish before this process does
    declare -A ancestorProcessIds
    ancestorProcessId="${processId}"
    while [[ -n "${ancestorProcessId}" ]] && [[ "${ancestorProcessId}" -gt 0 ]]; do
      ancestorProcessIds["${ancestorProcessId}"]=1
      ancestorProcessId=$(ps -o ppid= -p "${ancestorProcessId}" 2>/dev/null || true)
      ancestorProcessId=$(prepareValue "${ancestorProcessId}")
    done
    declare -A runningProcessIds
    for subProcessId in "${subProcessIds[@]}"; do
      if [[ -n "${ancestorProcessIds[${subProcessId}]+x}" ]]; then
        continue
      fi
      # only scripts of this run, a foreign top-level script of the session (for example the shell of a tool that
      # started ads) does not finish before this process does
      # stderr first: the process may have finished, and a failing < redirect reports on the stderr in effect then
      if tr '\0' '\n' 2>/dev/null < "/proc/${subProcessId}/environ" | grep -qxF "anodosysRunId=${anodosysRunId}"; then
        runningProcessIds["${subProcessId}"]=0
      fi
    done
    while [[ "${#runningProcessIds[@]}" -gt 0 ]]; do
      sleep 0.5
      for runningProcessId in "${!runningProcessIds[@]}"; do
        if [[ $(ps -p "${runningProcessId}" | wc -l) -eq 1 ]]; then
          unset 'runningProcessIds[${runningProcessId}]'
        fi
      done
    done
    # give the output buffer a chance
    sleep 1
    if [[ "${lastExitCode}" -gt 0 ]]; then
      >&2 echo "Finished unexpectedly"
    else
      echo "Finished"
    fi
  else
    if [[ "${action}" == "steps" ]]; then
      sleep 1
    fi
  fi

  if [[ $(type -t logClose) == "function" ]]; then
    logClose
  fi
}

trap finish EXIT

# actions sourced directly (proxy, server actions, actions of extensions) end without the messages and the waiting of
# finish, but the output that went into the log pipe still has to reach the terminal, also when they exit early
actionFinish()
{
  if [[ $(type -t logClose) == "function" ]]; then
    logClose
  fi
}

scriptName="${0##*/}"
# the original command line, written into the log file of the system
anodosysCommandLine="${scriptName} $*"

# shows the logo on stderr above usage and error messages, when it goes to a terminal and was not shown yet
showBanner()
{
  if [[ -t 2 ]] && [[ -z "${anodosysBannerShown}" ]]; then
    source "${anodosysPath}/banner.sh" >&2
    anodosysBannerShown=1
  fi
}

usage()
{
  local extensionName="${1}"

  showBanner
  cat >&2 << EOF

usage: ads <ACTION>

ACTION:
EOF

  if [[ -z "${extensionName}" ]]; then
cat >&2 << EOF

  list                          List all known systems
  extension                     Install, update, remove, list and search extensions with their dependencies
  update                        Update Anodosys to the latest or a given release (--applicationVersion)
  version                       Show the installed version

  construct                     Create or update system components
  reset                         Remove all generated data of the system

  host                          Check host requirements
  init                          Pull the images required for building
  build                         Build the target images and push if required
  rebuild                       Re-build the target images and push if required
  shell                         Re-build the target images
  rise                          Create the containers from source images and run installation process
  source                        Create the containers from source images
  install                       Run installation process with created containers from source images
  image                         Build the image from running containers
  push                          Push the built images to remote
  prepare                       Pull the built images required for running
  run                           Create the container from built images and start them
  create                        Create the container from built images
  start                         Start the containers with created containers from built images
  stop                          Stop the containers
  restart                       Re-start the containers
  teardown                      Teardown the containers
  remove                        Remove the containers
  clean                         Remove the the built images
  purge                         Stop and remove the containers
  erase                         Stop and remove the containers and remove the build images
  destroy                       Remove the built images locally and remotely

  config                        Show the complete configuration of the system
  names                         Show the names of images and containers of the system
  status                        Show a current status of images and containers of the system
  volumes                       Show the details of all volumes
  paths                         Show the details of all paths
  ports                         Show the details of all ports
  log                           Show the log of the system (--lines <number>, --follow)
  proxy                         Manage the proxy for the host names of all systems (start, stop, restart, update, status, remove, hosts)
  connect                       Connect a container to the network of the system (<container> [--disconnect])

  bash                          Open a bash shell in a container
  cmd                           Execute a command in a container
  cmdi                          Execute a command in a container in interactive mode
  cmdiq                         Execute a command in a container in interactive mode and without any messages
  cmdq                          Execute a command in a container without any messages
  copy                          Copy a local file into a container
  exec                          Copy and execute a local script in a container
EOF
  fi

  if [[ -z "${extensionName}" ]] && [[ -n "${systemActionPath}" ]] && [[ -d "${systemActionPath}" ]]; then
    systemActions=( $(find "${systemActionPath}/" -name "*.sh" -exec basename {} .sh \; | sort -n) )
    if [[ -n "${systemActions[*]}" ]]; then
      >&2 echo ""
      for systemAction in "${systemActions[@]}"; do
        systemActionDescription=
        if [[ -f "${systemActionPath}/${systemAction}.txt" ]]; then
          systemActionDescription=$(cat "${systemActionPath}/${systemAction}.txt")
        fi
        >&2 echo "  $(printf '%-30s' "${systemAction}")${systemActionDescription}"
      done
    fi
  fi

  for anodosysUserExtension in "${anodosysUserExtensions[@]}"; do
    if [[ -z "${extensionName}" ]] || { [[ -n "${extensionName}" ]] && [[ "${extensionName}" == "${anodosysUserExtension}" ]]; }; then
      if [[ -d "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/" ]]; then
        userExtensionActions=( $(find "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/" -name "*.sh" -exec basename {} .sh \; | sort -n) )
      else
        userExtensionActions=()
      fi
      if [[ -n "${userExtensionActions[*]}" ]]; then
        >&2 echo ""
        for userExtensionAction in "${userExtensionActions[@]}"; do
          userExtensionActionDescription=
          if [[ -f "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/${userExtensionAction}.txt" ]]; then
            userExtensionActionDescription=$(cat "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/${userExtensionAction}.txt")
          fi
          >&2 echo "  $(printf '%-30s' "${anodosysUserExtension}:${userExtensionAction}")${userExtensionActionDescription}"
        done
      fi
    fi
  done

  for anodosysExtension in "${anodosysExtensions[@]}"; do
    if [[ -z "${extensionName}" ]] || { [[ -n "${extensionName}" ]] && [[ "${extensionName}" == "${anodosysExtension}" ]]; }; then
      if [[ -d "${anodosysExtensionPath}/${anodosysExtension}/action/server/" ]]; then
        extensionActions=( $(find "${anodosysExtensionPath}/${anodosysExtension}/action/server/" -name "*.sh" -exec basename {} .sh \; | sort -n) )
      else
        extensionActions=()
      fi
      if [[ -n "${extensionActions[*]}" ]]; then
        >&2 echo ""
        for extensionAction in "${extensionActions[@]}"; do
          extensionActionDescription=
          if [[ -f "${anodosysExtensionPath}/${anodosysExtension}/action/server/${extensionAction}.txt" ]]; then
            extensionActionDescription=$(cat "${anodosysExtensionPath}/${anodosysExtension}/action/server/${extensionAction}.txt")
          fi
          >&2 echo "  $(printf '%-20s' "${extensionAction}")${extensionActionDescription}"
        done
      fi
    fi
  done

  cat >&2 << EOF

Example: ads build

--help, -h or -? with an action also shows this list and does not run the action.

EOF
}

if ! command -v jcp >/dev/null 2>&1; then
  >&2 echo "Please install required package: jcp"
  exit 1
fi

if ! command -v j2v >/dev/null 2>&1; then
  >&2 echo "Please install required package: j2v"
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  >&2 echo "Please install required package: jq"
  exit 1
fi

if ! command -v ts >/dev/null 2>&1; then
  >&2 echo "Please install required package: moreutils"
  exit 1
fi

scriptName="${BASH_SOURCE[0]}"
if [[ -L "${scriptName}" ]]; then
  scriptName=$(readlink -f "${scriptName}")
fi

if [[ -z "${GID}" ]]; then
  GID=$(id -g)
  export GID
fi

anodosysPath=$(cd -P "$(dirname "${scriptName}")" && pwd)
export anodosysPath

# extensions are managed independently of any system configuration
if [[ "${1}" == "extension" ]]; then
  shift
  exec "${anodosysPath}/extension.sh" "$@"
fi

# --help, -h or -? anywhere in the arguments shows the usage and never runs the action (ads purge --help), the arguments
# after -- belong to the command an action runs in a container
anodosysHelpRequested=0
for anodosysArgument in "$@"; do
  case "${anodosysArgument}" in
    --) break;;
    --help|-h|-\?) anodosysHelpRequested=1;;
  esac
done
# a construct shows its own usage, see below
if [[ "${anodosysHelpRequested}" == 1 ]] && [[ "${1}" != "construct" ]]; then
  source "${anodosysPath}/app/path.sh"
  usage
  exit 0
fi

if [[ "${1}" == "update" ]]; then
  shift
  exec "${anodosysPath}/update.sh" "$@"
fi

if [[ "${1}" == "version" ]]; then
  if [[ -L "$(dirname "${anodosysPath}")/current" ]]; then
    basename "${anodosysPath}"
  elif [[ -d "${anodosysPath}/.git" ]]; then
    git -C "${anodosysPath}" describe --tags --always --dirty
  else
    echo "unknown"
  fi
  exit 0
fi

anodosysAppPath="${anodosysPath}/app"
export anodosysAppPath

anodosysExtensionPath=
anodosysExtensions=
anodosysActionSystemPath=
anodosysActionServerPath=
anodosysUserPath=
anodosysUserExtensionPath=
anodosysUserExtensions=
anodosysUserActionSystemPath=
anodosysUserActionServerPath=
source "${anodosysAppPath}/path.sh"
source "${anodosysAppPath}/log.sh"

# listing systems does not depend on any system configuration
if [[ "${1}" == "list" ]]; then
  source "${anodosysActionSystemPath}/list.sh"
  exit 0
fi

fileName=
force=0
localImages=0
declare -A prepareParameters=()
# the arguments after -- belong to the command an action runs in a container (ads cmd cli -- php bin/magento --version),
# they are passed on unchanged instead of being read as options of Anodosys
anodosysCommandArguments=()
anodosysCommandSeparator=0
anodosysArguments=()
for anodosysArgument in "$@"; do
  if [[ "${anodosysCommandSeparator}" == 1 ]]; then
    anodosysCommandArguments+=( "${anodosysArgument}" )
  elif [[ "${anodosysArgument}" == "--" ]]; then
    anodosysCommandSeparator=1
  elif [[ "${anodosysArgument}" == "--help" ]] || [[ "${anodosysArgument}" == "-h" ]] || [[ "${anodosysArgument}" == "-?" ]]; then
    # only for a construct (see above), removed so that it does not take the next argument as its value
    continue
  else
    anodosysArguments+=( "${anodosysArgument}" )
  fi
done
set -- "${anodosysArguments[@]}"
unset anodosysArguments anodosysArgument
source "${anodosysAppPath}/prepare-parameters.sh"
if [[ "${anodosysHelpRequested}" == 1 ]]; then
  if [[ -z "${2}" ]]; then
    usage
    exit 0
  fi
  # read by the construct scripts
  helpRequested=1
fi
# the --local flag is stored as localImages to avoid a variable named like the builtin
if test "${prepareParameters["local"]+isset}"; then
  localImages="${prepareParameters["local"]}"
  unset local
fi
export force
export localImages
export env

source "${anodosysAppPath}/lib.sh"

# the proxy serves all systems, so it does not depend on any system configuration
if [[ "${1}" == "proxy" ]]; then
  trap actionFinish EXIT
  source "${anodosysActionSystemPath}/proxy.sh"
  exit 0
fi

if [[ -n "${server}" ]]; then
  export server
fi

# the second argument of construct is the type of the construct, not a system name
if [[ -z "${systemName}" ]] && [[ -z "${fileName}" ]] && [[ "${1}" != "construct" ]] && [[ "${action}" != "bash" ]] && [[ "${action}" != "cmd" ]] && [[ "${action}" != "cmdi" ]] && [[ "${action}" != "cmdiq" ]] && [[ "${action}" != "cmdq" ]] && [[ "${action}" != "config" ]] && [[ "${action}" != "copy" ]] && [[ "${action}" != "exec" ]] && [[ -n "${2}" ]]; then
  systemName="${2}"
fi

if [[ -n "${systemName}" ]] && [[ -z "${fileName}" ]] && [[ -f "${anodosysUserPath}/systems.json" ]]; then
  fileName=$(jq -r --arg name "${systemName}" '.[$name] // empty' "${anodosysUserPath}/systems.json")
fi

if [[ -z "${fileName}" ]]; then
  if [[ ! -f anodosys.json ]] && [[ ! -f ads.json ]] && { test -f anodosys/anodosys.json; test -f anodosys/ads.json; }; then
    cd anodosys
  elif [[ ! -f anodosys.json ]] && [[ ! -f ads.json ]] && { test -f ads/anodosys.json; test -f ads/ads.json; }; then
    cd ads
  elif [[ ! -f anodosys.json ]] && [[ ! -f ads.json ]] && { test -f ../anodosys.json; test -f ../ads.json; }; then
    cd ..
  elif [[ ! -f anodosys.json ]] && [[ ! -f ads.json ]] && { test -f ../ads/anodosys.json; test -f ../ads/ads.json; }; then
    cd ../ads
  fi

  systemPath="${PWD}"
  export systemPath

  # a construct can create a new system, for example ads construct magento in an empty directory
  if [[ ! -f anodosys.json ]] && [[ ! -f ads.json ]] && [[ "${1}" != "construct" ]]; then
    showBanner
    >&2 echo "Could not find anodosys.json or ads.json in directory: ${PWD}"
    exit 1
  fi

  if [[ -f "anodosys.json" ]]; then
    fileName="anodosys.json"
  else
    fileName="ads.json"
  fi
else
  systemPath=$(dirname "${fileName}")
  export systemPath
fi

systemActionPath="${systemPath}/action"

if [[ ! -f "${fileName}" ]] && [[ "${1}" != "construct" ]]; then
  showBanner
  >&2 echo "Could not find configuration at: ${fileName}"
  exit 1
fi

action="${1}"
if [[ -z "${action}" ]]; then
  >&2 echo "No action defined!"
  usage
  exit 1
fi
export action

for anodosysUserExtension in "${anodosysUserExtensions[@]}"; do
  if [[ -f "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/system/${action}.sh" ]]; then
    source "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/system/${action}.sh"
    exit 0
  fi
done

for anodosysExtension in "${anodosysExtensions[@]}"; do
  if [[ -f "${anodosysExtensionPath}/${anodosysExtension}/action/system/${action}.sh" ]]; then
    source "${anodosysExtensionPath}/${anodosysExtension}/action/system/${action}.sh"
    exit 0
  fi
done

if [[ -f "${anodosysUserActionSystemPath}/${action}.sh" ]]; then
  source "${anodosysUserActionSystemPath}/${action}.sh"
  exit 0
fi

if [[ -f "${anodosysActionSystemPath}/${action}.sh" ]]; then
  source "${anodosysActionSystemPath}/${action}.sh"
  exit 0
fi

source "${anodosysAppPath}/step-scripts.sh"

if [[ "${action}" == "reset" ]]; then
  reset=1
else
  reset=0
fi
export reset

anodosysConfigurationFile=
source "${anodosysAppPath}/configuration.sh"

systemName=$(jq -r '.global .systemName //empty' "${anodosysConfigurationFile}")

if [[ -z "${systemName}" ]]; then
  >&2 echo "No system name defined!"
  exit 1
fi
export systemName

if [[ "${action}" != "construct" ]] && [[ "${action}" != "list" ]] && [[ "${action}" != "bash" ]] && [[ "${action}" != "cmd" ]] && [[ "${action}" != "cmdi" ]] && [[ "${action}" != "cmdiq" ]] && [[ "${action}" != "cmdq" ]] && [[ "${action}" != "config" ]] && [[ "${action}" != "copy" ]] && [[ "${action}" != "exec" ]] && [[ "${action}" != "names" ]] && [[ "${action}" != "ports" ]] && [[ "${action}" != "reset" ]] && [[ "${action}" != "status" ]] && [[ "${action}" != "step" ]] && [[ "${action}" != "volumes" ]] && [[ "${action}" != "log" ]] && [[ "${action}" != "connect" ]]; then
  # Show the logo once per top-level run in a terminal, before the output is passed to the log file, and not for ads
  # calls made by scripts
  if [[ -t 1 ]] && [[ -z "${anodosysBannerShown}" ]]; then
    source "${anodosysPath}/banner.sh"
    export anodosysBannerShown=1
  fi
  logStart "${systemName}" "${anodosysCommandLine}"
  logName "${systemName}"
fi

setServerConfiguration "${systemName}" "system"

readarray -d : -t actionParts < <(printf '%s' "${action}")

if test "${actionParts[1]+isset}"; then
  actionExtension="${actionParts[0]}"
  action="${actionParts[1]}"

  for anodosysUserExtension in "${anodosysUserExtensions[@]}"; do
    if [[ "${anodosysUserExtension}" == "${actionExtension}" ]] && [[ -f "${anodosysUserExtensionPath}/${actionExtension}/action/server/${action}.sh" ]]; then
      trap actionFinish EXIT
      source "${anodosysUserExtensionPath}/${actionExtension}/action/server/${action}.sh"
      exit 0
    fi
  done

  for anodosysExtension in "${anodosysExtensions[@]}"; do
    if [[ "${anodosysExtension}" == "${actionExtension}" ]] && [[ -f "${anodosysExtensionPath}/${actionExtension}/action/server/${action}.sh" ]]; then
      trap actionFinish EXIT
      source "${anodosysExtensionPath}/${actionExtension}/action/server/${action}.sh"
      exit 0
    fi
  done
fi

if [[ -f "${systemActionPath}/${action}.sh" ]]; then
  trap actionFinish EXIT
  source "${systemActionPath}/${action}.sh"
  exit 0
fi

for anodosysUserExtension in "${anodosysUserExtensions[@]}"; do
  if [[ -f "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/${action}.sh" ]]; then
    trap actionFinish EXIT
    source "${anodosysUserExtensionPath}/${anodosysUserExtension}/action/server/${action}.sh"
    exit 0
  fi
done

for anodosysExtension in "${anodosysExtensions[@]}"; do
  if [[ -f "${anodosysExtensionPath}/${anodosysExtension}/action/server/${action}.sh" ]]; then
    trap actionFinish EXIT
    source "${anodosysExtensionPath}/${anodosysExtension}/action/server/${action}.sh"
    exit 0
  fi
done

if [[ -f "${anodosysUserActionServerPath}/${action}.sh" ]]; then
  trap actionFinish EXIT
  source "${anodosysUserActionServerPath}/${action}.sh"
  exit 0
fi

if [[ -f "${anodosysActionServerPath}/${action}.sh" ]]; then
  trap actionFinish EXIT
  source "${anodosysActionServerPath}/${action}.sh"
  exit 0
fi

for anodosysUserExtension in "${anodosysUserExtensions[@]}"; do
  if [[ "${action}" == "${anodosysUserExtension}" ]]; then
    logDisable
    action="extension"
    usage "${anodosysUserExtension}"
    exit 1
  fi
done

for anodosysExtension in "${anodosysExtensions[@]}"; do
  if [[ "${action}" == "${anodosysExtension}" ]]; then
    logDisable
    action="extension"
    usage "${anodosysExtension}"
    exit 1
  fi
done

source "${anodosysAppPath}/steps.sh"
