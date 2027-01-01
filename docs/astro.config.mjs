import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

import node from "@astrojs/node";

import starlightOpenAPI, { openAPISidebarGroups } from 'starlight-openapi'
import tailwindcss from "@tailwindcss/vite";

import svelte from '@astrojs/svelte';

// https://astro.build/config
export default defineConfig({
  integrations: [starlight({
    title: 'wanderer Documentation',
    logo: {
      light: '/src/assets/logo_text_dark.svg',
      dark: '/src/assets/logo_text_light.svg',
      replacesTitle: true
    },
    social: [
      { icon: 'github', label: 'GitHub', href: 'https://github.com/open-wanderer/wanderer' },
    ],
    components: {
      Footer: './src/components/footer.astro'
    },
    plugins: [
      starlightOpenAPI([
        {
          base: 'api-reference',
          label: 'API Reference',
          schema: 'wanderer.openapi.json',
          sidebar: {
            operations: {
              
            }
          }
        },
      ]),
    ],
    sidebar: [
      {
        label: 'Welcome to wanderer',
        link: '/welcome'
      },
      {
        label: 'Using wanderer',
        items: [{
          label: 'Authentication',
          link: '/use/authentication/'
        }, {
          label: 'Create/Edit a trail',
          link: '/use/create-a-trail/'
        },
        {
          label: 'Categories',
          link: '/use/categories/'
        },
        {
          label: 'Summit logs',
          link: '/use/summit-logs/'
        },
        {
          label: 'Merge trails',
          link: '/use/merge-trails/'
        },
        {
          label: 'Interact with the community',
          link: '/use/community-interaction/'
        },
        {
          label: 'Share trails',
          link: '/use/share-trails/'
        }, {
          label: 'Lists',
          link: '/use/lists/'
        },
        {
          label: 'Statistics',
          link: '/use/statistics/'
        },
        {
          label: 'Customize the map',
          link: '/use/customize-map/'
        },
        {
          label: 'Import/Export',
          link: '/use/import-export/'
        },
        {
          label: 'Plugins',
          link: '/use/plugins/'
        },
        ]
      },
      {
        label: 'Using the app',
        badge: { text: 'Beta', variant: 'caution' },
        items: [
          { label: 'Getting started', link: '/app/getting-started/' },
          { label: 'What works where', link: '/app/what-works-where/' },
          { label: 'Find trails', link: '/app/find-trails/' },
          { label: 'Trail details', link: '/app/trail-details/' },
          { label: 'Record a trail', link: '/app/record-a-trail/' },
          { label: 'Plan a route', link: '/app/plan-a-route/' },
          { label: 'Create & edit a trail', link: '/app/edit-a-trail/' },
          { label: 'Navigate a trail', link: '/app/navigate-a-trail/' },
          { label: 'Offline use', link: '/app/offline-use/' },
          { label: 'Lists', link: '/app/lists/' },
          { label: 'Profile', link: '/app/profile/' },
          { label: 'App settings', link: '/app/settings/' },
          { label: 'Troubleshooting', link: '/app/troubleshooting/' },
        ]
      },
      {
        label: 'Running wanderer',
        items: [
          {
            label: 'Installation',
            items: [
              { label: 'Quickstart', link: '/run/installation/quick' },
              { label: 'Manual Docker Setup', link: '/run/installation/docker' },
              { label: 'Install from Source', link: '/run/installation/from-source' },
              { label: 'Plugin installation', link: '/run/installation/plugins' },
            ]
          },
          {
            label: 'Environment configuration',
            link: '/run/environment-configuration/'
          },
          {
            label: 'Frontend configuration',
            items: [
              { label: 'Edit the "About" section', link: '/run/frontend-configuration/about' },
              { label: 'Landing page and footer', link: '/run/frontend-configuration/instance-settings' },
            ]
          },
          {
            label: 'Backend configuration',
            items: [
              { label: 'Overview', link: '/run/backend-configuration/' },
              { label: 'SMTP', link: '/run/backend-configuration/smtp/' },
              { label: 'Authentication Providers', link: '/run/backend-configuration/auth-providers/' },
              { label: 'Backing up your server', link: '/run/backend-configuration/backup-server/' },
              { label: 'Custom categories', link: '/run/backend-configuration/custom-categories/' },
              { label: 'Adjust Filesize Limits', link: '/run/backend-configuration/adjust-filesize-limits/' },
              { label: 'Mobile app support', link: '/run/backend-configuration/mobile-app/' },
              { label: 'Region catalogue', link: '/run/backend-configuration/region-catalogue/' },
              { label: 'Custom map tiles & assets', link: '/run/backend-configuration/map-tiles/' },
            ]
          }
        ]
      },
      {
        label: 'Develop wanderer',
        items: [
          {
            label: 'Local development',
            link: '/develop/local-development/'
          },
          {
            label: 'App development',
            link: '/develop/app-development/'
          },
          {
            label: 'API',
            link: '/develop/api/'
          },
          {
            label: 'Federation',
            link: '/develop/federation/'
          },
          {
            label: 'Plugin System',
            link: '/develop/plugin-system/'
          },
        ]
      },
      ...openAPISidebarGroups,
      {
        label: 'Changelog',
        link: '/changelog/',
      }],
    customCss: ['./src/custom.css', './src/tailwind.css', '@fontsource/ibm-plex-sans/400.css', '@fontsource/ibm-plex-sans/600.css', '@fontsource/ibm-plex-mono/400.css', '@fontsource/ibm-plex-mono/600.css']
  }), svelte()],
  output: "server",
  vite: {
    plugins: [tailwindcss()],
    server: {
      // In production the reverse proxy of wanderer.to does this.
      proxy: {
        '/server/': {
          target: 'https://open-wanderer.github.io',
          changeOrigin: true,
          rewrite: (path) => `/servers${path}`,
        },
      },
    },
  },
  adapter: node({
    mode: "standalone"
  }),
  redirects: {
    '/run/changelog/': '/changelog/',
    '/run/backup-server/': '/run/backend-configuration/backup-server/',
    '/run/custom-categories/': '/run/backend-configuration/custom-categories/',
  },
});
