<#
    CPS-Local.ps1 - SETTINGS FOR THIS USB STICK ONLY
    ================================================
    This file is created from CPS-Local.example.ps1 the first time the menu
    runs. It holds this stick's secrets and any setting it changes.

      - It is NEVER uploaded to GitHub (it is listed in .gitignore).
      - It is NEVER replaced when the stick updates itself.
      - It IS copied when you copy the stick, so copies work straight away.

    Treat the stick like a key: anyone holding it can read this file.

    The easy way to change it is CPS MENU.cmd -> option 6.

    To override any other setting, copy its line from CPS-Config.ps1 into the
    table below, for example:

        ZeroTouch = $true
#>

@{
    # Password for the CPS administrator account created on sub-hire laptops.
    # Must match the password in the answer file (autounattend.xml).
    AdminAccountPassword = ''

    # Only needed if the GitHub repository is private. A fine-grained token
    # with read-only access to Contents on that one repository.
    GitHubToken = ''

    # Wi-Fi networks put on laptops, tried in this order. Easiest to set with
    # CPS MENU.cmd option 6. Written by hand, each one looks like:
    #   @{ Name = 'CPS Wi-Fi Network'; Password = 'CHANGE_ME'; Security = 'WPA2'; Hidden = $false; Enabled = $true }
    WifiNetworks = @()
}
