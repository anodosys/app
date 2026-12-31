#!/bin/bash -e
# shellcheck disable=SC2154

# Host ports of all systems are assigned in <user var path>/ports.json, so that several systems can run at the same time
# and a system keeps its ports: the first system that requests a host port keeps it, a later request for a taken port
# gets the next free one, and every assignment is kept, also when the container is removed. Assignments of systems that
# are no longer registered (ads purge removes the system) do not block a port, and are dropped when another system gets
# their port. A new system is registered after its containers were created, until then <user var path>/ports-runs.json has
# the run (anodosysRunId) that creates it: its ports are taken while this run goes on.

portRegistryFile()
{
  echo "${anodosysUserVarPath}/ports.json"
}

# shellcheck disable=SC2034
typeset -fx portRegistryFile

portRegistryRunsFile()
{
  echo "${anodosysUserVarPath}/ports-runs.json"
}

# shellcheck disable=SC2034
typeset -fx portRegistryRunsFile

# whether a run of Anodosys still goes on: its id starts with the process id, and the process has the id in its
# environment (the process id may have been used again)
portRegistryRunActive()
{
  local runId="${1}"

  if tr '\0' '\n' 2>/dev/null < "/proc/${runId%%.*}/environ" | grep -qxF "anodosysRunId=${runId}"; then
    echo 1
  else
    echo 0
  fi
}

# shellcheck disable=SC2034
typeset -fx portRegistryRunActive

# systems with the run that assigned ports to them, as a JSON object, without the runs that ended
portRegistryRuns()
{
  local runsFile
  local systemName
  local runId
  local activeSystems=()

  runsFile=$(portRegistryRunsFile)

  if [[ -s "${runsFile}" ]]; then
    while IFS=$'\t' read -r systemName runId; do
      if [[ $(portRegistryRunActive "${runId}") == 1 ]]; then
        activeSystems+=( "${systemName}" "${runId}" )
      fi
    done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' "${runsFile}" 2>/dev/null || true)
  fi

  jq -cn --args '$ARGS.positional | [range(0; length; 2) as $index | {(.[$index]): .[$index + 1]}] | add // {}' \
    -- "${activeSystems[@]}"
}

# shellcheck disable=SC2034
typeset -fx portRegistryRuns

# names of the registered systems as a JSON array, or null when there is no systems file (then every assignment counts)
portRegistrySystems()
{
  local systemsFile="${anodosysUserPath}/systems.json"

  if [[ -n "${anodosysUserPath}" ]] && [[ -s "${systemsFile}" ]] && jq -e 'type == "object"' "${systemsFile}" >/dev/null 2>&1; then
    jq -c 'keys' "${systemsFile}"
  else
    echo "null"
  fi
}

# shellcheck disable=SC2034
typeset -fx portRegistrySystems

# host ports that containers of other systems bind or request, also stopped ones and those created before the registry
portRegistryForeignPorts()
{
  local systemName="${1}"

  docker ps -a -q | xargs -r docker inspect --format '{{ json . }}' 2>/dev/null \
    | jq -r --arg project "${systemName}" \
      'select((.Config.Labels["com.docker.compose.project"] // "") != $project)
        | .HostConfig.PortBindings // {} | to_entries[] | .value[]? | .HostPort | select(. != null and . != "")'
}

# shellcheck disable=SC2034
typeset -fx portRegistryForeignPorts

# returns the host port assigned to a container port, without assigning one: portRegistryLookup <system> <server>
# <container port>
portRegistryLookup()
{
  local systemName="${1}"
  local serverName="${2}"
  local containerPort="${3}"
  local registryFile

  registryFile=$(portRegistryFile)

  if [[ -f "${registryFile}" ]]; then
    jq -r --arg key "${systemName}/${serverName}/${containerPort}" '.[$key] // empty' "${registryFile}"
  fi
}

# shellcheck disable=SC2034
typeset -fx portRegistryLookup

# returns the host port for a requested one, assigns and stores it if needed: portRegistryAssign <system> <server>
# <container port> <requested host port>
portRegistryAssign()
{
  local systemName="${1}"
  local serverName="${2}"
  local containerPort="${3}"
  local requestedPort="${4}"
  local registryFile
  local key
  local hostPort
  local takenPorts
  local registeredSystems
  local runsFile
  local runs
  local releasedKeys
  local releasedKey

  registryFile=$(portRegistryFile)
  runsFile=$(portRegistryRunsFile)
  key="${systemName}/${serverName}/${containerPort}"

  (
    # servers are created in parallel, so the registry is locked while a port is assigned
    flock 9

    if [[ ! -f "${registryFile}" ]]; then
      echo "{}" > "${registryFile}"
    fi

    # also when the system has its port already: a purged system that is created again is not registered either
    runs=$(portRegistryRuns)
    if [[ -n "${anodosysRunId}" ]]; then
      jq -c --arg system "${systemName}" --arg run "${anodosysRunId}" '. + {($system): $run}' <<< "${runs}" \
        > "${runsFile}.tmp"
      mv "${runsFile}.tmp" "${runsFile}"
    fi

    hostPort=$(jq -r --arg key "${key}" '.[$key] // empty' "${registryFile}")

    if [[ -z "${hostPort}" ]]; then
      registeredSystems=$(portRegistrySystems | jq -c --argjson runs "${runs}" 'if . == null then . else . + ($runs | keys) end')

      readarray -t takenPorts < <(
        jq -r --arg key "${key}" --arg system "${systemName}" --argjson registered "${registeredSystems}" \
          'to_entries[] | select(.key != $key)
            | (.key | split("/")[0]) as $owner
            | select($registered == null or $owner == $system or ($registered | index($owner) != null))
            | .value | tostring' "${registryFile}"
        portRegistryForeignPorts "${systemName}"
      )

      hostPort="${requestedPort}"
      while printf '%s\n' "${takenPorts[@]}" | grep -qx "${hostPort}"; do
        hostPort=$((hostPort + 1))
      done

      readarray -t releasedKeys < <(
        jq -r --arg system "${systemName}" --argjson registered "${registeredSystems}" --argjson port "${hostPort}" \
          'to_entries[] | select(.value == $port and $registered != null)
            | (.key | split("/")[0]) as $owner
            | select($owner != $system and ($registered | index($owner) == null))
            | .key' "${registryFile}"
      )

      jq --arg key "${key}" --argjson port "${hostPort}" --args \
        'reduce $ARGS.positional[] as $released (.; del(.[$released])) + {($key): $port}' \
        "${releasedKeys[@]}" < "${registryFile}" > "${registryFile}.tmp"
      mv "${registryFile}.tmp" "${registryFile}"

      for releasedKey in "${releasedKeys[@]}"; do
        if [[ -n "${releasedKey}" ]]; then
          >&2 echo "Host port: ${hostPort} was assigned to: ${releasedKey} of a removed system, assigned it to: ${key}"
        fi
      done

      if [[ "${hostPort}" != "${requestedPort}" ]]; then
        >&2 echo "Host port: ${requestedPort} is used by another system, assigned host port: ${hostPort} to: ${key}"
      fi
    fi

    echo "${hostPort}"
  ) 9>"${registryFile}.lock"
}

# shellcheck disable=SC2034
typeset -fx portRegistryAssign

# returns a container port specification ([ip:]host:container[/protocol]) with the assigned host port:
# portRegistryResolve <system> <server> <specification>
portRegistryResolve()
{
  local systemName="${1}"
  local serverName="${2}"
  local specification="${3}"
  local protocol=
  local parts
  local hostIp=
  local hostPort
  local containerPort

  if [[ "${specification}" == */* ]]; then
    protocol="/${specification##*/}"
    specification="${specification%/*}"
  fi

  readarray -d : -t parts < <(printf '%s' "${specification}")

  if [[ "${#parts[@]}" -eq 3 ]]; then
    hostIp="${parts[0]}:"
    hostPort="${parts[1]}"
    containerPort="${parts[2]}"
  elif [[ "${#parts[@]}" -eq 2 ]]; then
    hostPort="${parts[0]}"
    containerPort="${parts[1]}"
  else
    # only a container port, Docker picks the host port
    echo "${specification}${protocol}"
    return 0
  fi

  if [[ ! "${hostPort}" =~ ^[0-9]+$ ]]; then
    echo "${hostIp}${hostPort}:${containerPort}${protocol}"
    return 0
  fi

  hostPort=$(portRegistryAssign "${systemName}" "${serverName}" "${containerPort}${protocol}" "${hostPort}")
  echo "${hostIp}${hostPort}:${containerPort}${protocol}"
}

# shellcheck disable=SC2034
typeset -fx portRegistryResolve
