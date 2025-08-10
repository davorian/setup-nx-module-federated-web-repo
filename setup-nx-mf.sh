#!/bin/bash
set -uo pipefail  # Exit on error, undefined variable, or failed pipe
# below is for debugging
# set -x
# --- Helper Functions ---
# Get the absolute path to the directory containing the script.
if [ -z "${BASH_SOURCE+x}" ]; then
    echo "BASH_SOURCE is not set.  This script must be sourced, not executed directly." >&2
    exit 1
fi
SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
TEMPLATE_DIR="$SCRIPT_DIR/templates"

# Helper function to get array index
array_index() {
  local needle="$1"
  local haystack=("${@:2}")
  for i in "${!haystack[@]}"; do
    if [[ "${haystack[i]}" == "$needle" ]]; then
      echo "$i"
      return 0
    fi
  done
  return 1 # Not found
}

# Helper to derive web remote port.
get_web_remote_port() {
  local app_name="$1"
  local port=$((WEB_HOST_PORT + ($(array_index "$app_name" "${WEB_APPS[@]}") + 1)))
  echo "$port"
}

# --- Generate app.tsx dynamically for web_host ---
generate_web_host_app_tsx() {
  local app_tsx_path="apps/web_host/src/app/app.tsx"

  # Ensure the target directory exists
  mkdir -p "$(dirname "$app_tsx_path")"

  # Start building the content
  cat <<EOF > "$app_tsx_path"
import { loadRemote } from '@module-federation/runtime';
import { lazy } from 'react';
import { Route, BrowserRouter as Router, Routes } from 'react-router-dom';
import NxWelcome from './nx-welcome';

EOF

  # Dynamically add remote imports
  local index=1
  for remote in "${WEB_APPS[@]}"; do
    echo "// @ts-expect-error different type but it works as expected" >> "$app_tsx_path"
    echo "const RemoteApp$index = lazy(async () => await loadRemote('${remote}/App'));" >> "$app_tsx_path"
    ((index++))
  done

  # Add the function component
  cat <<EOF >> "$app_tsx_path"

export function App() {
  return (
    <Router>
      <Routes>
         <Route path="/" element={<NxWelcome title='Home Page' />} />
EOF

  # Dynamically add remote routes
  local index=1
  for remote in "${WEB_APPS[@]}"; do
    echo "        <Route path=\"/remote$index/*\" element={<RemoteApp$index />} />" >> "$app_tsx_path"
    ((index++))
  done

  # Close the component
  cat <<EOF >> "$app_tsx_path"
      </Routes>
    </Router>
  );
}

export default App;
EOF

  echo "✅ Successfully generated $app_tsx_path with dynamic remotes."
}

# Helper to derive mob remote port.
get_mob_remote_port() {
  local app_name="$1"
  local remote_ports=()
  local remote_port=""

    if [ "$app_type" = "remote" ]; then
        local index=0
        # Dynamically generate remote_ports based on MOB_HOST_PORT
        for ((i=1; i<=MOB_REMOTE_COUNT; i++)); do
            remote_ports+=("$((MOB_HOST_PORT + i))")
        done

        for app in "${MOB_APPS[@]}"; do
            if [ "$app" = "$app_name" ]; then
                remote_port="${remote_ports[$index]}"
                break
            fi
            ((index++))
        done

        if [ -z "$remote_port" ]; then
            echo "Error: Could not determine port for remote $app_name" >&2
            exit 1
        fi
    fi
  echo "$remote_port"
}
# Function to create a generalized rspack.config.mjs for web (host or remote)
create_web_rspack_config() {
  local app_name="$1"
  local app_type="$2"
  local port="$3"
  local public_path

  if [ "$app_type" = "host" ]; then
    public_path="/"
  else
    public_path="auto"
  fi

  export PORT="$port"  # Export PORT for envsubst
  export PUBLIC_PATH="$public_path" # Export PUBLIC_PATH for envsubst
  export NODE_ENV="development"

  envsubst < "$TEMPLATE_DIR/web_rspack_config.mjs.template" > "$app_name"/rspack.config.mjs
}

# Function to create a generalized rspack.config.mjs for mobile (host or remote)
create_mob_rspack_config() {
        # --- Helper Function Mobile Config ---
    local app_name="$1"
    local app_type="$2"  # "host" or "remote"
    local remote_ports=()  # Initialize as empty array
    local remote_port=""

    if [ "$app_type" = "remote" ]; then
      remote_port=$(get_mob_remote_port "$app_name")
    fi

    # Construct the remotes configuration for the mobile host.
    local remote_config=""
    if [ "$app_type" = "host" ]; then
        remote_config="{"
        for ((i=0; i<${#MOB_APPS[@]}; i++)); do
            app=${MOB_APPS[$i]}
            port=$((MOB_HOST_PORT + i + 1))
            remote_config+="\"$app\": \`$app@http://localhost:$port/$\{platform}/mf-manifest.json\`, "
        done
        # Remove trailing comma and space, then add closing brace.
        remote_config=${remote_config%, }
        remote_config+="}"
    else
        remote_config="{}" # Empty object for remotes.
    fi

    # Set the environment variable for substitution.
    REMOTE_CONFIG="$remote_config"
    export REMOTE_CONFIG app_name app_type

  envsubst < "$TEMPLATE_DIR/mob_rspack_config.mjs.template" > "$app_name"/rspack.config.mjs
}

# Function to create getSharedDependencies.js for mob projects
create_mob_shared_deps() {
    # --- Helper Function Shared Deps ---
    local app_name="$1"
    local project_root="$2"
    export app_name
    envsubst < "$TEMPLATE_DIR/getSharedDependencies.js.template" > "$project_root"/"$app_name"/getSharedDependencies.js
}

# Function to create project.json files
create_project_json() {
    # --- Helper Function Project JSON ---
    local app_name="$1"
    local app_type="$2"
    local scope="$3"
    local project_root="$4"
    local template_file="$TEMPLATE_DIR/project.json.web.template" # Default

    case "$scope" in
      mob* ) template_file="$TEMPLATE_DIR/project.json.mob.template" ;;
    esac

    export app_name app_type scope project_root
    envsubst < "$template_file" > "$project_root"/"$app_name"/project.json
}

# Function to create modulefederation.config.js for web projects - host
create_web_mf_host_config() {
    # --- Helper Function: Web MF Host Config ---
    local app_name="$1"
    local project_root="$2"
    local remotes_string=""

    # Build the remotes string dynamically
    for ((i=0; i<${#WEB_APPS[@]}; i++)); do
      app=${WEB_APPS[$i]}
      port=$((WEB_HOST_PORT + i + 1))
      remotes_string+="    \"$app\": \"$app@http://localhost:$port/remoteEntry.js\","
      remotes_string+=$'\n'
    done
    # Remove trailing comma and newline, if present
    if [[ -n "$remotes_string" ]]; then
      remotes_string=${remotes_string%,$'\n'}
    fi

    export app_name remotes_string

    # Use envsubst with a here-document (correctly!)
    envsubst <<EOF > "$project_root"/"$app_name"/modulefederation.config.js
const { dependencies } = require('../../package.json'); // Corrected path

module.exports = {
  name: '\$app_name',
  remotes: {\$remotes_string
  },
  shared: {
    react: { singleton: true, requiredVersion: dependencies['react'] },
    'react-dom': { singleton: true, requiredVersion: dependencies['react-dom'] },
    'react-router-dom': { singleton: true, requiredVersion: dependencies['react-router-dom'] },
  },
};
EOF
}

# Function to create modulefederation.config.js for web projects - remotes
create_web_mf_remote_config() {
  # --- Helper Function: Web MF Remote Config ---
  local app_name="$1"
  local project_root="$2"

  export app_name

  # Use envsubst with a here-document (correctly!)
    envsubst <<EOF > "$project_root"/"$app_name"/modulefederation.config.js
const { dependencies } = require('../../package.json'); // Corrected path

module.exports = {
  name: '\$app_name',
  exposes: {
    './App': './src/app/app',
  },
  filename: 'remoteEntry.js',
  shared: {
    react: { singleton: true, requiredVersion: dependencies['react'] },
    'react-dom': { singleton: true, requiredVersion: dependencies['react-dom'] },
    'react-router-dom': { singleton: true, requiredVersion: dependencies['react-router-dom'] },
  },
};
EOF
}

# Function to create tsconfig.app.json
create_tsconfig_app() {
        # --- Helper Function tsconfig app ---
    local app_name="$1"
    local project_root="$2"
    export app_name project_root
    envsubst < "$TEMPLATE_DIR/tsconfig.app.json.template" > "$project_root"/"$app_name"/tsconfig.app.json
}

# Function to create tsconfig.json
create_tsconfig() {
        # --- Helper Function tsconfig  ---
    local app_name="$1"
    local project_root="$2"
    export app_name project_root
    envsubst < "$TEMPLATE_DIR/tsconfig.json.template" > "$project_root"/"$app_name"/tsconfig.json
}

# Function to create tsconfig.spec.json
create_tsconfig_spec() {
        # --- Helper Function tsconfig spec ---
    local app_name="$1"
    local project_root="$2"
    export app_name project_root
    envsubst < "$TEMPLATE_DIR/tsconfig.spec.json.template" > "$project_root"/"$app_name"/tsconfig.spec.json
}

# Function to create tsconfig.lib.json
create_tsconfig_lib() {
    local lib_name="$1"
    local project_root="$2"
    export lib_name project_root # Added Export
    envsubst < "$TEMPLATE_DIR/tsconfig.lib.json.template" > "$project_root"/"$lib_name"/tsconfig.lib.json
}

# Function to create index.html from template
create_index_html() {
    local app_name="$1"
    local project_root="$2"
    export projectName=$app_name
    envsubst < "$TEMPLATE_DIR/index.html.template" > "$project_root"/"$app_name"'/src/index.html'
}

# Function to create bootstrap.tsx
create_bootstrap_tsx() {
    local app_name="$1"
    local project_root="$2"
    cp "$TEMPLATE_DIR/bootstrap.tsx.template" "$project_root"/"$app_name"'/src/bootstrap.tsx'
}

# --- Variable Initialization ---

# 1. Accept all defaults?
read -p "Accept all defaults? (y/n): " ACCEPT_DEFAULTS
ACCEPT_DEFAULTS=${ACCEPT_DEFAULTS:-n}  # Default to 'n' if Enter is pressed

# 2. Set default values (important to do this *before* the conditional prompts)
NODE_VERSION=${NODE_VERSION:-22.3.0}
WORKSPACE_NAME=${WORKSPACE_NAME:-nx-mf-workspace}
WEB_REMOTE_COUNT=${WEB_REMOTE_COUNT:-4}
MOB_REMOTE_COUNT=${MOB_REMOTE_COUNT:-4}
WEB_HOST=${WEB_HOST:-web_host}
WEB_HOST_PORT=${WEB_HOST_PORT:-4200}
MOB_HOST=${MOB_HOST:-mob_host}
MOB_HOST_PORT=${MOB_HOST_PORT:-8081}
WEB_LIB_COUNT=${WEB_LIB_COUNT:-2}
MOB_LIB_COUNT=${MOB_LIB_COUNT:-2}
LOG_FILE="nx-workspace-creation.log"
WEB_APPS=()
MOB_APPS=()
WEB_LIBS=()
MOB_LIBS=()


# 3. Node Version (Parametric, with default)
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
    read -p "Enter Node.js version to use (Press Enter for default: $NODE_VERSION): " NODE_VERSION_INPUT
    NODE_VERSION=${NODE_VERSION_INPUT:-$NODE_VERSION} # Use default if input is empty
fi

# 4. Workspace Name
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  read -p "Enter workspace name (Press Enter for default: $WORKSPACE_NAME): " WORKSPACE_NAME_INPUT
  WORKSPACE_NAME=${WORKSPACE_NAME_INPUT:-$WORKSPACE_NAME}
fi

# 5. Web Remotes
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  read -p "Enter number of Web remotes (Press Enter for default: $WEB_REMOTE_COUNT): " WEB_REMOTE_COUNT_INPUT
  WEB_REMOTE_COUNT=${WEB_REMOTE_COUNT_INPUT:-$WEB_REMOTE_COUNT}
fi

# 6. Mobile Remotes
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  read -p "Enter number of Mobile remotes (Press Enter for default: $MOB_REMOTE_COUNT): " MOB_REMOTE_COUNT_INPUT
  MOB_REMOTE_COUNT=${MOB_REMOTE_COUNT_INPUT:-$MOB_REMOTE_COUNT}
fi

# 7. Web Remote Names
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  for ((i = 1; i <= WEB_REMOTE_COUNT; i++)); do
    read -p "Enter name for Web remote #$i (Press Enter for default: web_remote$i): " REMOTE_NAME
    WEB_APPS+=("${REMOTE_NAME:-web_remote$i}")
  done
else
  for ((i = 1; i <= WEB_REMOTE_COUNT; i++)); do
    WEB_APPS+=("web_remote$i")
  done
fi

# 8. Mobile Remote Names
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
 for ((i = 1; i <= MOB_REMOTE_COUNT; i++)); do
    read -p "Enter name for Mobile remote #$i (Press Enter for default: mob_remote$i): " REMOTE_NAME
    MOB_APPS+=("${REMOTE_NAME:-mob_remote$i}")
  done
else
  for ((i = 1; i <= MOB_REMOTE_COUNT; i++)); do
    MOB_APPS+=("mob_remote$i")
  done
fi

# 9. Web Host Name and Port
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  read -p "Enter Web host name (Press Enter for default: $WEB_HOST): " WEB_HOST_INPUT
  WEB_HOST=${WEB_HOST_INPUT:-$WEB_HOST}
  read -p "Enter Web host port (Press Enter for default: $WEB_HOST_PORT): " WEB_HOST_PORT_INPUT
  WEB_HOST_PORT=${WEB_HOST_PORT_INPUT:-$WEB_HOST_PORT}
fi

# 10. Mobile Host Name and Port
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  read -p "Enter Mobile host name (Press Enter for default: $MOB_HOST): " MOB_HOST_INPUT
  MOB_HOST=${MOB_HOST_INPUT:-$MOB_HOST}
  read -p "Enter Mobile host port (Press Enter for default: $MOB_HOST_PORT): " MOB_HOST_PORT_INPUT
  MOB_HOST_PORT=${MOB_HOST_PORT_INPUT:-$MOB_HOST_PORT}
fi

# 11. Web Libraries
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  for ((i = 1; i <= WEB_LIB_COUNT; i++)); do
    read -p "Enter name for Web library #$i (Press Enter for default: web-lib$i): " LIB_NAME
    WEB_LIBS+=("${LIB_NAME:-web-lib$i}")
  done
else
  for ((i = 1; i <= WEB_LIB_COUNT; i++)); do
    WEB_LIBS+=("web-lib$i")
  done
fi

# 12. Mobile Libraries
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
 for ((i = 1; i <= MOB_LIB_COUNT; i++)); do
    read -p "Enter name for Mobile library #$i (Press Enter for default: mob-lib$i): " LIB_NAME
    MOB_LIBS+=("${LIB_NAME:-mob-lib$i}")
  done
else
  for ((i = 1; i <= MOB_LIB_COUNT; i++)); do
    MOB_LIBS+=("mob-lib$i")
  done
fi

# --- Workspace Creation ---

# Check if the workspace directory already exists and remove it.
if [ -d "$WORKSPACE_NAME" ]; then
  echo "🗑️  Removing existing workspace directory: $WORKSPACE_NAME"
  rm -rf "$WORKSPACE_NAME"
fi

# --- Node Version Handling ---

# 1. Try to use nvm (if available)
if command -v nvm &> /dev/null; then
    echo "Switching to Node.js $NODE_VERSION using nvm..."
    export NVM_DIR="$([ -z "${XDG_CONFIG_HOME-}" ] && printf %s "${HOME}/.nvm" || printf %s "${XDG_CONFIG_HOME}/nvm")"
    [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"

    nvm use "$NODE_VERSION" || {
        echo "❌ Failed to switch to Node.js $NODE_VERSION.  Trying to install..."
        nvm install "$NODE_VERSION" || {
            echo "❌ Failed to install or switch to Node.js $NODE_VERSION.  Falling back to system Node.js."
            # Don't exit here.  Fall back to system Node.
        }
        nvm use "$NODE_VERSION"
    }
else
    echo "⚠️ nvm not found. Using system Node.js.  For best results, install nvm: https://github.com/nvm-sh/nvm"
fi

# 2. Check Node Version (if not using nvm, or if nvm use failed)
#   We only check if we ended up with a version *other* than the requested one.
CURRENT_NODE_VERSION=$(node -v | sed 's/^v//')  # Remove the "v" prefix
if [[ "$(nvm current)" != "v$NODE_VERSION" ]] && [[ "$(nvm current)" != "$NODE_VERSION" ]] ; then
    if [[ "$(printf '%s\n' "$CURRENT_NODE_VERSION" "16.0.0" | sort -V | head -n1)" = "$CURRENT_NODE_VERSION" ]]; then
         echo "❌ Your Node.js version ($CURRENT_NODE_VERSION) is too old.  Please use Node.js 16 or later." >&2
         exit 1
    fi
fi

# Clear Caches (Good practice)
if [[ "$ACCEPT_DEFAULTS" != "y" ]]; then
  echo "Clearing Yarn and npm caches..."
  yarn cache clean
  npm cache clean --force
fi

echo "🚀 Creating NX workspace (logging to $LOG_FILE)..."
echo "npx create-nx-workspace@latest $WORKSPACE_NAME --nx-cloud=skip --preset=apps --routing=false --packageManager=yarn --interactive=false 2>&1 | tee $LOG_FILE"
npx create-nx-workspace@latest "$WORKSPACE_NAME" --nx-cloud=skip --preset=apps --routing=false --packageManager=yarn --interactive=false 2>&1 | tee "$LOG_FILE"
echo "✅ NX Workspace creation test."
# Ensure the command succeeded before proceeding
if [ $? -ne 0 ]; then
  echo "❌ NX Workspace creation command failed. Check $LOG_FILE" >&2
  exit 1  # Exit immediately
fi

# --- IMMEDIATE Error Check ---
if [ ! -f "$WORKSPACE_NAME/package.json" ]; then
  echo "❌ NX Workspace creation failed. package.json not found. Check $LOG_FILE" >&2
  exit 1  # Exit immediately
fi

echo "✅ NX Workspace created successfully."

# Change into the newly created workspace directory.
cd "$WORKSPACE_NAME" || { echo "❌ Failed to enter workspace directory: $WORKSPACE_NAME" >&2; exit 1; }

# Create apps and libs directories
mkdir -p apps libs

# --- File Copying and Generation ---

if [ ! -f "tsconfig.base.json" ]; then
  echo "❌ tsconfig.base.json is missing. Creating a default version..."
cat <<EOF > tsconfig.base.json
{
  "extends": "@nx/js/tsconfig.base",
  "compilerOptions": {
    "rootDir": ".",
    "baseUrl": ".",
    "paths": {}
  }
}
EOF
fi

# Create Workspace Root Files
cp ../templates/gitignore.template .gitignore
cp ../templates/prettierignore.template .prettierignore
cp ../templates/prettierrc.template .prettierrc
cp ../templates/eslint.config.mjs.template eslint.config.mjs
cp ../templates/jest.config.ts.template jest.config.ts
cp ../templates/jest.preset.js.template jest.preset.js

echo "Node.js version: $(node -v)"  # Verify the correct version is being used.
echo "Yarn version: $(yarn -v)"

echo "📦 Installing NX plugins, Rspack, Re.Pack, and Zephyr..."
yarn add -D @nx/react @nx/react-native @nx/rspack @callstack/repack react-native zephyr-rspack-plugin
# Refresh the Nx installation.
yarn install

# Function to create .env file
create_env_file() {
  local app_name="$1"
  local project_root="$2"
  local port="$3" # Port is no longer used here, but kept for consistency, in case we want some remotes in .env

  cat <<EOF > "$project_root/$app_name/.env"
REMOTE_BASE_URL="http://localhost"
EOF
}


# Function to create web and mob applications and libraries
create_app_or_lib() {
  local name="$1"
  local type="$2"  # "host", "remote", or "library"
  local scope="$3" # "web", "mob", "web-component", "mob-component"
  local generator="$4"
  local project_root="$5" # "apps" or "libs"

  local style_option="--style=scss" # Default to scss for applications

  if [[ "$generator" == "@nx/react:library" ]]; then
    style_option="--style=none" # For libraries
  fi

  npx nx g "$generator" "$name" \
    --directory="$project_root/$name" \
    --unitTestRunner=jest \
    --e2eTestRunner=none \
    --no-interactive \
    --skipFormat \
    "$style_option"

   # Only move index.html for applications
   if [[ "$generator" != "@nx/react:library" ]]; then
       create_index_html "$name" "$project_root"
       create_bootstrap_tsx "$name" "$project_root" # <---- Add this line

       # Construct main.tsx
              local init_call="" # Initialize to empty string
                    local imports=""
                     local port
              # Install and modify main.tsx *only* for web applications
             if [[ "$scope" == "web" ]]; then
                   if [ "$type" == "host" ]; then
                     port="$WEB_HOST_PORT"
                   else
                     port=$(get_web_remote_port "$name")
                   fi
                   create_env_file "$name" "$project_root" "$port"

                   # Create init call string (ONLY for the host) and imports
                   local init_call=""  # Initialize to empty string
                   local imports="" # Initialize to empty string

                   if [ "$type" == "host" ]; then
                     imports+=$'import { StrictMode, lazy, Suspense } from "react";\n import { createRoot } from "react-dom/client";\n import { BrowserRouter } from "react-router-dom"; \n import { init } from "@module-federation/runtime";'
                     init_call=$'init({\n  name: "'$name'",'$'\n  remotes: ['
                     for app in "${WEB_APPS[@]}"; do
                       if [[ "$app" != "$name" ]]; then  # Don't include the host itself!
                         local remote_port=$(get_web_remote_port "$app")
                         init_call+=$'\n {\n      name: "'$app'",'$'\n      entry: `${process.env.REMOTE_BASE_URL}:"'$remote_port'"'$'/remoteEntry.js?v=${+Date.now()}`,\n },'
                       fi
                     done
                     init_call=${init_call%,}  # Remove trailing comma and newline
                     init_call+=$'\n ]\n });'
                   fi

                   # Use 'envsubst' to inject the init_call into main.tsx.template
                   export init_call imports app_name="$name" # Export for substitution.
                   envsubst < "$TEMPLATE_DIR/main.tsx.template" > "$project_root/$name/src/main.tsx"
                 fi

        # Delete default rspack.config.js
          rm "$project_root"/"$name"/rspack.config.js
           # Delete default index.html
         rm "$project_root"/"$name"/index.html
   fi
       # Rename styles.css to styles.scss if it exists.
     if [ -f "$project_root/$name/src/app/styles.css" ]; then
       mv "$project_root/$name/src/app/styles.css" "$project_root/$name/src/app/styles.scss"
     fi

  create_project_json "$name" "$type" "$scope" "$project_root"
  create_tsconfig "$name" "$project_root"
  create_tsconfig_spec "$name" "$project_root"
    [[ "$generator" != *@nx/react:library ]] &&  create_tsconfig_app "$name" "$project_root"
    [[ "$generator" == *@nx/react:library ]] && create_tsconfig_lib "$name" "$project_root"
  if [[ "$scope" == "web" ]]; then
  # Install dependencies *only* for applications
    if [[ "$generator" != "@nx/react:library" ]]; then
      echo "📦 Installing dependencies for $name..."
      yarn add react-router-dom process
    fi
  fi
  if [[ "$type" == "host" || "$type" == "remote" ]]; then
    if [[ "$scope" == "web" ]]; then
        local port
        if [ "$type" == "host" ]; then
          port="$WEB_HOST_PORT"
        else
          port=$(get_web_remote_port "$name")
        fi
      create_web_rspack_config "$project_root/$name" "$type" "$port"
      if [ "$type" == "host" ]; then
            create_web_mf_host_config "$name" "$project_root"
          else
            create_web_mf_remote_config "$name" "$project_root"
      fi
    elif [[ "$scope" == "mob" ]]; then
      if [ "$type" == "host" ]; then
            create_mob_rspack_config "$project_root/$name" "host"
      else
            create_mob_rspack_config "$project_root/$name" "remote"
      fi
    fi
      [[ "$scope" == "mob" ]] && create_mob_shared_deps "$name" "$project_root"
  fi
}

# --- Generate Applications ---

echo "🌐 Creating Web host: $WEB_HOST..."
create_app_or_lib "$WEB_HOST" "host" "web" "@nx/react:application" "apps"

for app in "${WEB_APPS[@]}"; do
  echo "🌐 Creating Web remote: $app..."
  create_app_or_lib "$app" "remote" "web" "@nx/react:application" "apps"
done

generate_web_host_app_tsx

echo "📱 Creating Mobile host: $MOB_HOST..."
create_app_or_lib "$MOB_HOST" "host" "mob" "@nx/react-native:app" "apps"

for app in "${MOB_APPS[@]}"; do
  echo "📱 Creating Mobile remote: $app..."
  create_app_or_lib "$app" "remote" "mob" "@nx/react-native:app" "apps"
done

# --- Generate Libraries ---
for lib in "${WEB_LIBS[@]}"; do
    echo "Creating Web library: $lib..."
    create_app_or_lib "$lib" "library" "web-component" "@nx/react:library" "libs"
done

for lib in "${MOB_LIBS[@]}"; do
    echo "Creating Mobile library: $lib..."
    create_app_or_lib "$lib" "library" "mob-component" "@nx/react:library" "libs"
done

# --- Regenerate NX Cache ---
echo "🔄 Regenerating NX cache..."
npx nx reset

echo "🎉 Setup Complete!"
echo "Next steps:"
echo "Start the development servers:"
echo "npx nx serve $WEB_HOST"
echo "npx nx run-ios $MOB_HOST"
