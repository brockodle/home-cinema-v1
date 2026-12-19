export {
  assertJwtSecretConfigured,
  signAuthToken,
  verifyAuthToken,
  type AuthTokenClaims,
} from "./auth-jwt.js";
export {
  hashPassword,
  validatePasswordPolicy,
  verifyPassword,
} from "./auth-password.js";
export {
  authUserCount,
  findUserByEmail,
  findUserById,
  publicUser,
  type AuthUserRow,
} from "./auth-store.js";
export {
  createApiAuthGate,
  isPublicApiPath,
  isPrivateClientIp,
  isPublicAppHost,
  lanOpenAuthEnabled,
  shouldAllowLanOpen,
  requireAuth,
  resolveAuthUser,
} from "./auth-middleware.js";
export { corsOriginResolver, allowedCorsOrigins } from "./auth-cors.js";
export {
  maybeBootstrapAuthUser,
  registerAuthRoutes,
} from "./auth-routes.js";
