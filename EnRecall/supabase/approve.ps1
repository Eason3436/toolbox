# Run locally. The device code stays on this computer. Only SQL is printed.
param([switch]$Claude,[switch]$PatternEditor)
$ErrorActionPreference = 'Stop'
$secret = Read-Host 'Device pairing code (only from your own phone)' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
try {
  $code = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim()
  if ($code -cnotmatch '^[A-Za-z0-9_-]{16,128}$') { throw 'Invalid code. Enter only the last URL component.' }
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $digest = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($code))).Replace('-','').ToLowerInvariant()
  } finally { $sha.Dispose() }
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
  $code=$null
  $secret.Dispose()
}
$ai=$Claude.IsPresent.ToString().ToLowerInvariant()
$edit=$PatternEditor.IsPresent.ToString().ToLowerInvariant()
@"
-- Approve only this exact locally verified device. Existing devices are unchanged.
WITH approved AS (
 INSERT INTO public.ios_devices(code_hash,claude_allowed,pattern_editor)
 VALUES ('$digest',$ai,$edit)
 ON CONFLICT DO NOTHING RETURNING code_hash
), cleaned AS (
 DELETE FROM enrecall_private.pending WHERE code_hash IN (SELECT code_hash FROM approved)
)
SELECT count(*) AS newly_approved FROM approved;
"@
