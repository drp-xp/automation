$ErrorActionPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Write-Host "=== Iniciando Setup Automatizado (Python + Zed) ===" -ForegroundColor Cyan

# Funcao para atualizar o PATH na sessao atual
function Refresh-EnvPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$machinePath;$userPath"
}

# Funcao para adicionar diretorio ao PATH permanente do Usuario se nao existir
function Add-ToUserPath {
    param([string]$NewPath)
    if (Test-Path $NewPath) {
        $currentUserPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
        if ($currentUserPath -notlike "*$NewPath*") {
            [System.Environment]::SetEnvironmentVariable("Path", "$currentUserPath;$NewPath", "User")
            Refresh-EnvPath
            Write-Host "   [+] Adicionado ao PATH: $NewPath" -ForegroundColor DarkGray
        }
    }
}

# 1. VERIFICACAO E PREPARACAO DOS GERENCIADORES DE PACOTES (WINGET -> CHOCO)
function Get-PackageManager {
    # Testa se WinGet existe e responde sem erro
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $null = winget --version
        if ($LASTEXITCODE -eq 0) { return "winget" }
    }

    Write-Host "[!] WinGet ausente ou quebrado. Tentando instalar/reparar WinGet..." -ForegroundColor Yellow
    try {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null
        Install-Module -Name Microsoft.WinGet.Client -Force -Repository PSGallery | Out-Null
        Repair-WinGetPackageManager -Force -Latest | Out-Null
        Refresh-EnvPath
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            $null = winget --version
            if ($LASTEXITCODE -eq 0) { return "winget" }
        }
    } catch {
        Write-Host "[!] Falha ao instalar WinGet. Partindo para o Chocolatey..." -ForegroundColor Yellow
    }

    # Testa se Chocolatey existe
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        return "choco"
    }

    # Instala Chocolatey como fallback
    Write-Host "[!] Instalando Chocolatey..." -ForegroundColor Yellow
    try {
        Set-ExecutionPolicy Bypass -Scope Process -Force
        Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://chocolatey.org'))
        Refresh-EnvPath
        if (Get-Command choco -ErrorAction SilentlyContinue) {
            return "choco"
        }
    } catch {
        Write-Host "[X] Erro critico: Nao foi possivel configurar WinGet nem Chocolatey." -ForegroundColor Red
        exit 1
    }
}

$pkgManager = Get-PackageManager
Write-Host "[OK] Gerenciador ativo: $($pkgManager.ToUpper())" -ForegroundColor Green

# 2. PYTHON: VERIFICAR, BUSCAR ULTIMA VERSAO E INSTALAR
Write-Host "`n--- Verificando Python ---" -ForegroundColor Cyan
Refresh-EnvPath
$pythonCmd = Get-Command python -ErrorAction SilentlyContinue

# Ignora o atalho falso da Microsoft Store (WindowsApps\python.exe)
if ($pythonCmd -and ($pythonCmd.Source -notlike "*WindowsApps*")) {
    $pyVer = & python --version 2>&1
    Write-Host "[OK] Python ja instalado ($pyVer). Pulando instalacao." -ForegroundColor Green
} else {
    Write-Host "[*] Buscando e instalando a ultima versao estavel do Python..." -ForegroundColor Yellow
    if ($pkgManager -eq "winget") {
        # Busca todos os IDs Python.Python.3.X, ordena numericamente e pega o mais recente
        $latestPyId = winget search --id Python.Python.3. --source winget |
                      Select-String -Pattern "Python\.Python\.3\.\d+" |
                      ForEach-Object { $_.Matches[0].Value } |
                      Sort-Object { [version]($_ -replace 'Python\.Python\.', '') } |
                      Select-Object -Last 1

        if (-not $latestPyId) { $latestPyId = "Python.Python.3.13" }
        Write-Host "   [+] Instalando pacote: $latestPyId" -ForegroundColor Gray
        winget install --id $latestPyId -e --source winget --accept-package-agreements --accept-source-agreements --silent
    } else {
        choco install python -y --no-progress
    }
}

# Garante configuracao do PATH do Python e Scripts (pip)
Refresh-EnvPath
$pyPaths = @(
    "$env:LOCALAPPDATA\Programs\Python\Python*",
    "$env:ProgramFiles\Python*",
    "C:\Python*"
)
foreach ($pattern in $pyPaths) {
    Get-Item $pattern -ErrorAction SilentlyContinue | ForEach-Object {
        Add-ToUserPath $_.FullName
        Add-ToUserPath "$($_.FullName)\Scripts"
    }
}

# 3. ZED EDITOR: VERIFICAR, INSTALAR E CONFIGURAR PATH
Write-Host "`n--- Verificando Zed Editor ---" -ForegroundColor Cyan
Refresh-EnvPath
$zedExe = "$env:LOCALAPPDATA\Programs\Zed\Zed.exe"

if ((Get-Command zed -ErrorAction SilentlyContinue) -or (Test-Path $zedExe)) {
    Write-Host "[OK] Zed ja instalado. Pulando instalacao." -ForegroundColor Green
} else {
    Write-Host "[*] Instalando Zed Editor..." -ForegroundColor Yellow
    if ($pkgManager -eq "winget") {
        winget install --id ZedIndustries.Zed -e --source winget --accept-package-agreements --accept-source-agreements --silent
    } else {
        choco install zed -y --no-progress
    }
}

# Garante que o Zed esteja no PATH do Usuario (para abrir via terminal com 'zed .')
Add-ToUserPath "$env:LOCALAPPDATA\Programs\Zed"
Add-ToUserPath "$env:LOCALAPPDATA\Programs\Zed\bin"

# 4. CONFIGURACAO DO ZED PARA PYTHON
Write-Host "`n--- Configurando Zed ---" -ForegroundColor Cyan
$zedConfigDir = "$env:APPDATA\Zed"
if (-not (Test-Path -Path $zedConfigDir)) {
    New-Item -ItemType Directory -Path $zedConfigDir -Force | Out-Null
}

$settingsPath = "$zedConfigDir\settings.json"
if (-not (Test-Path $settingsPath)) {
    $settingsJson = @'
{
  "theme": "One Dark",
  "buffer_font_size": 14,
  "format_on_save": "on",
  "languages": {
    "Python": {
      "tab_size": 4,
      "formatter": "language_server"
    }
  }
}
'@
    Set-Content -Path $settingsPath -Value $settingsJson -Encoding UTF8
    Write-Host "[OK] Arquivo settings.json criado." -ForegroundColor Green
} else {
    Write-Host "[OK] Arquivo settings.json ja existe (mantido sem sobrescrever)." -ForegroundColor Green
}

# 5. PIP E RUFF
Refresh-EnvPath
if ((Get-Command python -ErrorAction SilentlyContinue) -and ((Get-Command python).Source -notlike "*WindowsApps*")) {
    Write-Host "`n[*] Atualizando pip e instalando Ruff..." -ForegroundColor Yellow
    python -m pip install --upgrade pip --quiet
    python -m pip install ruff --quiet
}

Write-Host "`n=== Setup Finalizado! Reinicie o terminal para aplicar o PATH ===" -ForegroundColor Green
