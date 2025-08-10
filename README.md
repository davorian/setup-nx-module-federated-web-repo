# NX Module Federation Setup Script

## Overview

This bash script (`setup-nx-mf.sh`) automates the creation of a comprehensive NX monorepo workspace with Module Federation support for both web and mobile applications. It generates a complete development environment with host applications, remote applications, and shared libraries for both web (React) and mobile (React Native) platforms.

## Purpose

The script automates the complex process of:
- Setting up an NX workspace with Module Federation architecture
- Creating multiple web and mobile applications with proper federation configuration
- Establishing shared libraries for code reuse
- Configuring build tools (Rspack for web, Re.Pack for mobile)
- Setting up proper TypeScript, ESLint, and Prettier configurations
- Managing port assignments for development servers

## Prerequisites

- Node.js (version 16 or later, configurable via script)
- npm and yarn package managers
- Bash shell environment
- Optional: nvm (Node Version Manager) for automatic Node.js version switching

## Usage

### Basic Usage

```bash
./setup-nx-mf.sh
```

### Interactive Mode

When you run the script, it will prompt you for various configuration options:

1. **Accept all defaults?** - Choose 'y' to use all default values or 'n' to customize
2. **Node.js version** - Specify which Node.js version to use (default: 22.3.0)
3. **Workspace name** - Name of the NX workspace (default: nx-mf-workspace)
4. **Number of remotes** - How many remote applications for web and mobile
5. **Remote names** - Custom names for each remote application
6. **Host configuration** - Names and ports for host applications
7. **Library configuration** - Names for shared libraries

### Default Configuration

If you accept all defaults, the script will create:
- **Web Host**: `web_host` (port 4200)
- **Web Remotes**: 4 applications (`web_remote1-4`, ports 4201-4204)
- **Mobile Host**: `mob_host` (port 8081)
- **Mobile Remotes**: 4 applications (`mob_remote1-4`, ports 8082-8085)
- **Libraries**: 2 web libraries and 2 mobile libraries

## Package.json Configuration

The script manages several package.json files throughout the workspace:

### Root Package.json

Located at `{workspace}/package.json`, contains:
- **Core Dependencies**:
  - `react`: UI library for web applications
  - `react-dom`: React rendering for web
  - `react-router-dom`: Routing for web applications
  - `react-native`: Framework for mobile applications
  - `process`: Node.js process polyfill for browser

- **Development Dependencies**:
  - `@nx/react`: NX plugin for React applications
  - `@nx/react-native`: NX plugin for React Native applications
  - `@nx/rspack`: NX plugin for Rspack bundler
  - `@callstack/repack`: Webpack-based bundler for React Native
  - `zephyr-rspack-plugin`: Module Federation plugin for Rspack

### Module Federation Configuration

The script creates `modulefederation.config.js` files that reference the root package.json:

```javascript
const { dependencies } = require('../../package.json');

module.exports = {
  name: 'app_name',
  shared: {
    react: { singleton: true, requiredVersion: dependencies['react'] },
    'react-dom': { singleton: true, requiredVersion: dependencies['react-dom'] },
    'react-router-dom': { singleton: true, requiredVersion: dependencies['react-router-dom'] },
  },
};
```

This ensures all federated modules share the same versions of critical dependencies.

## Project Structure

After running the script, your workspace will have:

```
nx-mf-workspace/
├── apps/
│   ├── web_host/           # Web host application
│   ├── web_remote1-4/      # Web remote applications
│   ├── mob_host/           # Mobile host application
│   └── mob_remote1-4/      # Mobile remote applications
├── libs/
│   ├── web-lib1-2/         # Web shared libraries
│   └── mob-lib1-2/         # Mobile shared libraries
├── package.json            # Root dependencies
├── nx.json                 # NX configuration
├── tsconfig.base.json      # Base TypeScript config
└── eslint.config.mjs       # ESLint configuration
```

## Key Features

### Module Federation Support
- **Web Applications**: Uses Rspack with Module Federation for micro-frontend architecture
- **Mobile Applications**: Uses Re.Pack for React Native Module Federation
- **Dynamic Remotes**: Host applications dynamically load remote modules at runtime
- **Shared Dependencies**: Singleton pattern for React and routing libraries

### Development Experience
- **Hot Module Replacement**: Fast refresh for both web and mobile
- **TypeScript Support**: Full TypeScript configuration for type safety
- **Code Quality**: ESLint and Prettier pre-configured
- **Testing**: Jest setup for unit testing

### Port Management
- Automatic port assignment for all applications
- Web host starts at port 4200
- Web remotes use sequential ports (4201, 4202, etc.)
- Mobile host starts at port 8081
- Mobile remotes use sequential ports (8082, 8083, etc.)

## Running the Applications

After setup completion:

### Web Development
```bash
# Start the web host
npx nx serve web_host

# Start a web remote
npx nx serve web_remote1
```

### Mobile Development
```bash
# iOS development
npx nx run-ios mob_host

# Android development
npx nx run-android mob_host
```

### Building for Production
```bash
# Build web applications
npx nx build web_host
npx nx build web_remote1

# Build mobile applications
npx nx build-ios mob_host
npx nx build-android mob_host
```

## Templates

The script uses templates located in the `templates/` directory for generating configuration files:
- `web_rspack_config.mjs.template` - Rspack configuration for web apps
- `mob_rspack_config.mjs.template` - Re.Pack configuration for mobile apps
- `project.json.web.template` - NX project configuration for web
- `project.json.mob.template` - NX project configuration for mobile
- `tsconfig.*.template` - TypeScript configurations
- `main.tsx.template` - Application entry point
- `bootstrap.tsx.template` - Bootstrap file for Module Federation

## Environment Variables

Each application includes a `.env` file with:
- `REMOTE_BASE_URL`: Base URL for loading remote modules (default: "http://localhost")

## Troubleshooting

### Common Issues

1. **Node Version Mismatch**
   - Install nvm for automatic version switching
   - Or manually switch to Node.js 16+ before running

2. **Port Conflicts**
   - Ensure ports 4200-4204 and 8081-8085 are available
   - Modify port variables if conflicts exist

3. **Build Failures**
   - Check `nx-workspace-creation.log` for detailed errors
   - Ensure all dependencies are properly installed with `yarn install`

4. **Module Federation Issues**
   - Verify all remote applications are running before starting the host
   - Check browser console for remote loading errors

## Customization

The script is highly customizable through:
- Variable defaults at the beginning of the script
- Template files in the `templates/` directory
- Helper functions for generating configurations

## License

This script is provided as-is for automating NX workspace setup with Module Federation support.