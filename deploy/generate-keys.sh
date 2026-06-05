#!/usr/bin/env bash
# Generates JWT secret, anon/service_role tokens, and a Postgres password
# for the PostgREST authenticator role.
# Output is sourced by install.sh — DO NOT add stdout noise.

set -euo pipefail

node -e "
const crypto = require('crypto');
const secret = crypto.randomBytes(48).toString('base64url');
const b64url = (o) => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o))
  .toString('base64').replace(/=+\$/, '').replace(/\+/g, '-').replace(/\//g, '_');
const sign = (p) => {
  const d = b64url({alg:'HS256',typ:'JWT'}) + '.' + b64url(p);
  return d + '.' + crypto.createHmac('sha256', secret).update(d).digest('base64')
    .replace(/=+\$/, '').replace(/\+/g, '-').replace(/\//g, '_');
};
const iat = Math.floor(Date.now()/1000);
const exp = iat + 60*60*24*365*10;
const anon = sign({iss:'disparo-prod',ref:'prod',role:'anon',iat,exp});
const svc  = sign({iss:'disparo-prod',ref:'prod',role:'service_role',iat,exp});
const pgpw = crypto.randomBytes(24).toString('base64url');

console.log('JWT_SECRET=' + secret);
console.log('ANON_KEY=' + anon);
console.log('SERVICE_KEY=' + svc);
console.log('POSTGREST_PASSWORD=' + pgpw);
"
