#include "ZSignBridge.h"
#include "bundle.h"
#include "openssl.h"
#include <openssl/err.h>
#include <openssl/provider.h>
#include <mutex>
#include <string>

extern std::string g_zkLastError;

namespace {
// zsign keeps global state, so only one operation may run at a time.
std::mutex zkMutex;

// Keychain Access and many issuers still export .p12 files with RC2 or 3DES,
// which OpenSSL 3 only reads through its legacy provider.
void loadProviders() {
    static std::once_flag once;
    std::call_once(once, [] {
        OSSL_PROVIDER_load(NULL, "default");
        OSSL_PROVIDER_load(NULL, "legacy");
        ERR_clear_error();
    });
}

void copyOut(const std::string &value, char *buffer, size_t length) {
    if (buffer && length) snprintf(buffer, length, "%s", value.c_str());
}

int fail(const char *fallback, char *error, size_t length) {
    copyOut(g_zkLastError.empty() ? fallback : g_zkLastError, error, length);
    return 1;
}
}

int zk_sign(const char *appPath, const char *certificatePath, const char *p12Path, const char *password,
            const char *profilePath, const char *entitlementsPath, int adhoc,
            char *error, size_t errorLength) {
    std::lock_guard<std::mutex> lock(zkMutex);
    g_zkLastError.clear();
    loadProviders();
    ERR_clear_error();
    ZLog::SetLogLever(ZLog::E_ERROR);
    ZSignAsset asset;
    if (!asset.Init(certificatePath, p12Path, profilePath, entitlementsPath, password, adhoc != 0, false, false)) {
        return fail("Could not load the signing identity.", error, errorLength);
    }
    ZBundle bundle;
    std::vector<std::string> none;
    if (!bundle.SignFolder(&asset, appPath, "", "", "", none, none, true, false, false)) {
        return fail("Signing failed.", error, errorLength);
    }
    return 0;
}

int zk_check_identity(const char *certificatePath, const char *p12Path, const char *password, const char *profilePath,
                      char *commonName, size_t commonNameLength,
                      char *teamID, size_t teamIDLength,
                      char *error, size_t errorLength) {
    std::lock_guard<std::mutex> lock(zkMutex);
    g_zkLastError.clear();
    loadProviders();
    ERR_clear_error();
    ZLog::SetLogLever(ZLog::E_ERROR);
    ZSignAsset asset;
    if (!asset.Init(certificatePath, p12Path, profilePath, "", password, false, false, false)) {
        return fail("The certificate, password and profile do not match.", error, errorLength);
    }
    copyOut(asset.m_strSubjectCN, commonName, commonNameLength);
    copyOut(asset.m_strTeamId, teamID, teamIDLength);
    return 0;
}
