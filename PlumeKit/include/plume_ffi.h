// C API of plume_ffi (PlumeKit/rust). Keep in sync with src/lib.rs.
//
// Every call blocks: run it on a background thread. Parameters and results are
// JSON strings; release every returned string with plume_string_free.
// Result envelope: {"ok":true,"data":...} or {"ok":false,"error":"..."}.

#ifndef PLUME_FFI_H
#define PLUME_FFI_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PlumeSession PlumeSession;

// Receives {"method":"device"|"sms","phones":[{"id":1,"number":"..."}]}.
// Returns a malloc'd string ({"code":"123456"} or {"sms":<id>}), or NULL to cancel.
typedef char *_Nullable (*PlumeTwoFactorCallback)(void *_Nullable ctx, const char *_Nonnull request_json);

// params: {"email","password","config_dir"} -> data: {"adsid","token"}
char *_Nonnull plume_login(const char *_Nonnull params_json,
                           PlumeTwoFactorCallback _Nullable two_factor,
                           void *_Nullable ctx,
                           PlumeSession *_Nullable *_Nonnull out_session);

// params: {"adsid","token","config_dir"} -> data: {"adsid","token"}
char *_Nonnull plume_session_restore(const char *_Nonnull params_json,
                                     PlumeSession *_Nullable *_Nonnull out_session);

// data: [{"team_id","name","type"}]
char *_Nonnull plume_list_teams(const PlumeSession *_Nonnull session);

// params: {"team_id"} -> [{"name","serial_number","machine_name","expiration","is_feather"}]
char *_Nonnull plume_list_certificates(const PlumeSession *_Nonnull session,
                                       const char *_Nonnull params_json);

// params: {"team_id","serial_number"} -> true. Apps signed with it stop opening.
char *_Nonnull plume_revoke_certificate(const PlumeSession *_Nonnull session,
                                        const char *_Nonnull params_json);

// params: {"team_id","bundle_id","app_name","executable_path"?,"device_udid","device_name",
//          "config_dir","output_dir","allow_certificate_reset"?,"is_refresh"?}
// data: {"p12_path","profile_path","bundle_id","expiration","new_certificate"}
char *_Nonnull plume_provision(const PlumeSession *_Nonnull session, const char *_Nonnull params_json);

void plume_session_free(PlumeSession *_Nullable session);
void plume_string_free(char *_Nullable s);

#ifdef __cplusplus
}
#endif

#endif
