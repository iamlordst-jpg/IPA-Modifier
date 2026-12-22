#ifndef ZSIGN_BRIDGE_H
#define ZSIGN_BRIDGE_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

/// `p12Path` may also be a DER private key, with the matching DER certificate in `certificatePath`.
/// Signs the .app bundle at `appPath` in place (nested frameworks and extensions included).
/// Pass empty strings for anything that does not apply. Returns 0 on success.
int zk_sign(const char *appPath, const char *certificatePath, const char *p12Path, const char *password,
            const char *profilePath, const char *entitlementsPath, int adhoc,
            char *error, size_t errorLength);

/// Checks that the .p12, password and provisioning profile belong together.
int zk_check_identity(const char *certificatePath, const char *p12Path, const char *password, const char *profilePath,
                      char *commonName, size_t commonNameLength,
                      char *teamID, size_t teamIDLength,
                      char *error, size_t errorLength);

#ifdef __cplusplus
}
#endif
#endif
