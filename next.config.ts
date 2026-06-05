import type { NextConfig } from 'next'

const nextConfig: NextConfig = {
  // Next.js 16 uses Turbopack by default
  reactStrictMode: true,

  // Standalone output for Docker
  output: 'standalone',

  // Include SQL migration files in the serverless bundle
  outputFileTracingIncludes: {
    '/api/setup/migrate': ['./lib/migrations/**/*'],
  },

  // Baileys + Pino pull in worker scripts / optional native deps that Next's
  // bundler can't resolve at build time. Leaving them as runtime require()
  // lets Node load them normally.
  serverExternalPackages: [
    '@whiskeysockets/baileys',
    'pino',
    'pino-pretty',
    'thread-stream',
  ],

  // Environment variables exposed to client
  env: {
    NEXT_PUBLIC_APP_NAME: 'Disparo',
  },

  // React Compiler for automatic memoization (moved from experimental in Next.js 16)
  reactCompiler: true,

  // Turbopack config
  turbopack: {
    // Set the workspace root to this directory
    root: __dirname,
  },

  // Image optimization
  images: {
    remotePatterns: [
      {
        protocol: 'https',
        hostname: 'picsum.photos',
      },
    ],
  },

  // Local dev: proxy Supabase-style URLs to local PostgREST
  // The Supabase JS client appends /rest/v1 to NEXT_PUBLIC_SUPABASE_URL.
  // When pointing at localhost:3000 (this dev server), we rewrite those paths
  // to the local PostgREST instance on port 3001.
  async rewrites() {
    const localPostgrest = process.env.LOCAL_POSTGREST_URL
    if (!localPostgrest) return []
    return [
      { source: '/rest/v1/:path*', destination: `${localPostgrest}/:path*` },
    ]
  },

  // Headers for security and CORS
  async headers() {
    const allowedOrigin = process.env.FRONTEND_URL || 'https://smartzap.vercel.app'
    return [
      {
        source: '/api/:path*',
        headers: [
          { key: 'Access-Control-Allow-Origin', value: allowedOrigin },
          { key: 'Access-Control-Allow-Methods', value: 'GET, POST, PUT, DELETE, PATCH, OPTIONS' },
          { key: 'Access-Control-Allow-Headers', value: 'Content-Type, Authorization, X-API-Key' },
        ],
      },
    ]
  },
}

export default nextConfig
