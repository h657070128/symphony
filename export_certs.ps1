$certs = Get-ChildItem -Path Cert:\LocalMachine\Root
$pem = ""
foreach ($cert in $certs) {
    $pem += "-----BEGIN CERTIFICATE-----`r`n"
    $pem += [Convert]::ToBase64String($cert.RawData, 'InsertLineBreaks') + "`r`n"
    $pem += "-----END CERTIFICATE-----`r`n"
}
$pem | Out-File -FilePath "C:\Users\suny18\git\symphony\windows_ca_certs.pem" -Encoding ASCII -NoNewline
Write-Host "Exported $($certs.Count) root certificates"
