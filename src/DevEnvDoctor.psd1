@{
    RootModule        = 'DevEnvDoctor.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'a7c3e4f5-b2d1-4e6f-9a8c-3d2e1f0b5a7c'
    Author            = 'DevEnvDoctor Contributors'
    CompanyName       = 'DevEnvDoctor'
    Copyright         = '(c) DevEnvDoctor. All rights reserved.'
    Description       = 'Windows Development Environment Doctor — one-click diagnostics and setup for WSL-based C++ dev environments.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Invoke-DevEnvCheck', 'Invoke-DevEnvFix', 'Invoke-DevEnvReport', 'Invoke-DevEnvPreset')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    FileList          = @('DevEnvDoctor.psm1')
}
