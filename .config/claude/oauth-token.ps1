# Sets Claude Code's long-lived token (from `claude setup-token`) from Windows
# Credential Manager, so it never sits in a file or the user environment. Only
# this session and the programs it starts see it, so start VS Code with `code`
# from PowerShell for Dev Containers to get it. Dot-sourced by the profile;
# install.ps1 passes -LookupOnly to check for a token without setting it.

param([switch]$LookupOnly)

function Read-ClaudeOAuthToken {
    # CredRead through P/Invoke: Credential Manager has no PowerShell cmdlet,
    # and cmdkey can store a password but never print it.
    if (-not ('Dotfiles.CredentialManager' -as [type])) {
        Add-Type -Namespace Dotfiles -Name CredentialManager -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
private struct Credential {
    public int Flags;
    public int Type;
    public string TargetName;
    public string Comment;
    public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
    public int CredentialBlobSize;
    public IntPtr CredentialBlob;
    public int Persist;
    public int AttributeCount;
    public IntPtr Attributes;
    public string TargetAlias;
    public string UserName;
}

[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
private static extern bool CredReadW(string target, int type, int flags, out IntPtr credential);

[DllImport("advapi32.dll")]
private static extern void CredFree(IntPtr buffer);

// Returns the password of a generic credential, or null if there is none.
public static string ReadGeneric(string target) {
    IntPtr pointer;
    if (!CredReadW(target, 1, 0, out pointer)) { return null; }
    try {
        Credential credential = (Credential)Marshal.PtrToStructure(pointer, typeof(Credential));
        if (credential.CredentialBlobSize == 0) { return null; }
        return Marshal.PtrToStringUni(credential.CredentialBlob, credential.CredentialBlobSize / 2);
    } finally {
        CredFree(pointer);
    }
}
'@
    }
    [Dotfiles.CredentialManager]::ReadGeneric('claude-code-oauth-token')
}

# A failure (Add-Type is blocked in Constrained Language Mode) only leaves the
# variable unset; it mustn't break the rest of the profile.
if (-not $LookupOnly -and -not $env:CLAUDE_CODE_OAUTH_TOKEN) {
    try {
        $claudeToken = Read-ClaudeOAuthToken
        if ($claudeToken) { $env:CLAUDE_CODE_OAUTH_TOKEN = $claudeToken }
    } catch {
        Write-Verbose "Couldn't read the Claude Code token from Credential Manager: $_"
    }
    Remove-Variable -Name claudeToken -ErrorAction SilentlyContinue
}
