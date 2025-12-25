#!/bin/bash
# Forge Installation Script
#
# Server Files: /mnt/server

readonly FORGE_API_URL="https://files.minecraftforge.net/maven/net/minecraftforge/forge/promotions_slim.json"
readonly FORGE_MAVEN_BASE="https://maven.minecraftforge.net/net/minecraftforge/forge"
readonly SERVER_LOCATION="/mnt/server"
FORGE_VERSION="$(echo "${FORGE_VERSION}" | tr -d ' ')"
MC_VERSION="$(echo "${MC_VERSION}" | tr -d ' ')"

main() {
    log_info "Starting Forge installation process..."

    install_dependencies

    mkdir -p ${SERVER_LOCATION}
    cd ${SERVER_LOCATION}

    resolve_forge_version
    download_forge
    install_forge
    cleanup
}


log_info() {
    echo "[INFO] $*"
}

log_error() {
    echo "[ERROR] $*"
}

install_dependencies() {
    log_info "Installing required dependencies..."

    if ! apk add --no-cache curl jq; then
        log_error "Failed to install curl and jq"
        exit 1
    fi

    local major_version=$(echo "${MC_VERSION}" | cut -d. -f2)
    local java_version

    if [ "${major_version}" -ge 21 ]; then
		java_version=21
	elif [ "${major_version}" -ge 16 ]; then
		java_version=17
	else
		java_version=8
	fi

    if ! apk add --no-cache "openjdk${java_version}"; then
        log_error "Failed to install Java ${java_version}"
        exit 1
    fi

    if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
        log_error "Dependency installation verification failed"
        exit 1
    fi

    if ! command -v java >/dev/null 2>&1; then
        log_error "Java installation verification failed!"
        exit 1
    fi

    log_info "All dependencies installed successfully"
    java -version 2>&1 | head -n1 | log_info "$(cat)"
}

get_forge_data() {
    local json_data
    if ! json_data=$(curl -sSL "${FORGE_API_URL}" 2>/dev/null); then
        log_error "Failed to fetch forge version data"
        exit 1
    fi

    echo "${json_data}" | jq '.promos | del(."latest-1.7.10") | del(."1.7.10-latest-1.7.10")'
}

resolve_forge_version() {
    if [[ -n ${FORGE_VERSION} ]]; then
        log_info "Using specified forge version: ${FORGE_VERSION}"
        DOWNLOAD_LINK=https://maven.minecraftforge.net/net/minecraftforge/forge/${FORGE_VERSION}/forge-${FORGE_VERSION}
        FORGE_JAR=forge-${FORGE_VERSION}*.jar
        return
    fi

    log_info "Fetching forge version data..."
    local forge_data=$(get_forge_data)

    if [[ "${MC_VERSION}" == "latest" || "${MC_VERSION}" == "" ]]; then
        log_info "Resolving latest Minecraft version"
        MC_VERSION=$(echo -e ${forge_data} | jq -r '
            to_entries[]
            | .key
            | select(contains("latest"))
            | split("-")[0]
        ' | sort -V | tail -1)
        log_info "Latest Minecraft version: ${MC_VERSION}"
    fi

    if [[ "${BUILD_TYPE}" != "recommended" && "${BUILD_TYPE}" != "latest" ]]; then
        BUILD_TYPE=recommended
    fi

    VERSION_KEY=$(echo -e ${forge_data} | jq -r --arg MC_VERSION "${MC_VERSION}" --arg BUILD_TYPE "${BUILD_TYPE}" '
        to_entries[]
        | .key
        | select(contains($MC_VERSION) and contains($BUILD_TYPE))
    ')

    if [[ "${VERSION_KEY}" == "" && "${BUILD_TYPE}" == "recommended" ]]; then 
        echo -e "Reverting to 'latest' build from 'recommended' as Forge does not have a corresponding 'recommended' build for your Minecraft version"
        VERSION_KEY=$(echo -e ${forge_data} | jq -r --arg MC_VERSION "${MC_VERSION}" '
            to_entries[]
            | .key
            | select(contains($MC_VERSION) and contains("latest"))
        ')
    fi

    if [[ "${VERSION_KEY}" == "" || "${VERSION_KEY}" == "null" ]]; then
        echo -e "The install failed because there is no valid version of forge for the version of minecraft selected."
        exit 1
    fi

    FORGE_VERSION=$(echo -e ${forge_data} | jq -r --arg VERSION_KEY "${VERSION_KEY}" '.[$VERSION_KEY]')

    if [[ "${MC_VERSION}" == "1.7.10" || "${MC_VERSION}" == "1.8.9" ]]; then
        DOWNLOAD_LINK=${FORGE_MAVEN_BASE}/${MC_VERSION}-${FORGE_VERSION}-${MC_VERSION}/forge-${MC_VERSION}-${FORGE_VERSION}-${MC_VERSION}
        FORGE_JAR=forge-${MC_VERSION}-${FORGE_VERSION}-${MC_VERSION}.jar

        if [[ "$MC_VERSION" == "1.7.10" ]]; then
            FORGE_JAR=forge-${MC_VERSION}-${FORGE_VERSION}-${MC_VERSION}-universal.jar
        fi

    else
        DOWNLOAD_LINK=${FORGE_MAVEN_BASE}/${MC_VERSION}-${FORGE_VERSION}/forge-${MC_VERSION}-${FORGE_VERSION}
        FORGE_JAR=forge-${MC_VERSION}-${FORGE_VERSION}.jar      
    fi

    log_info "Downloading Forge Version ${FORGE_VERSION}"
    log_info "Download link is ${DOWNLOAD_LINK}"
}

download_forge() {
    if [[ ! ${SERVER_JARFILE} = *\.jar ]]; then
        SERVER_JARFILE="${SERVER_JARFILE}.jar"
    fi

    if [[ -z "${DOWNLOAD_LINK}" ]]; then
        log_error "No download link for Forge installer provided!"
        exit 2
    fi

    if curl --output /dev/null --silent --head --fail ${DOWNLOAD_LINK}-installer.jar; then
        log_info "Forge installer link is valid"
    else
        log_error "Forge installer link is invalid!"
        exit 3
    fi

    log_info "Downloading Forge Installer..."
    curl -s -o installer.jar -sS ${DOWNLOAD_LINK}-installer.jar

    if [[ ! -f ./installer.jar ]]; then
        log_error "Error downloading Forge version ${FORGE_VERSION}!"
        exit 4
    fi
}

install_forge() {
    log_info "Installing Forge server..."

    local available_memory=$(free -m | awk 'NR==2{printf "%.0f", $7}')

    if [[ "${available_memory}" -lt 1024 ]]; then
        log_error "Insufficient memory for Forge installation"
        log_error "Available memory: ${available_memory}MB, Required: 1024MB minimum"
        log_error "Please make sure Memory value in the server Build Configuration is not set to 0!"
        exit 4
    fi

    if [[ "${SERVER_MEMORY:-0}" == "0" ]]; then
        log_info "Uncapped memory restriction detected, setting installer to use 1024MB of memory"
        INSTALL_MEMORY="1024"
    else
        INSTALL_MEMORY="${SERVER_MEMORY}"
    fi

    java -Xmx${INSTALL_MEMORY}m -Xms256m -jar installer.jar --installServer || {
        log_error "Forge installation failed!"
        exit 4
    }

    log_info "Forge installation completed successfully"
}

cleanup() {
    log_info "Starting cleanup..."
    log_info "Auto-accepting Minecraft EULA..."
    echo "eula=true" > eula.txt

    log_info "Deleting the bureaucratic bloat created by LexManos since this is the only thing keeping him from killing himself"
    mv forge-*-shim.jar ${SERVER_JARFILE}
    rm run.bat
    rm run.sh
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi