# The installed game's own classes, read from BepInEx\interop. Nothing is started or changed.
#   native-type.ps1 EnemyController [-Grep target]     fields, properties and methods of a type
#   native-type.ps1 -Find SetTarget                    which types have a member like this
# Marks methods that must not be patched: a struct larger than 8 bytes passed by value crashes the game (v0.1), as does CharacterBehaviour.OnReaction.
param([string]$Type, [string]$Grep = '.', [string]$Find)
. "$PSScriptRoot\common.ps1"
Add-Type -Path (Join-Path $root 'BepInEx\core\Mono.Cecil.dll')
$resolver = [Mono.Cecil.DefaultAssemblyResolver]::new(); foreach ($d in 'interop', 'core') { $resolver.AddSearchDirectory((Join-Path $root "BepInEx\$d")) }; $resolver.AddSearchDirectory([IO.Path]::GetDirectoryName([object].Assembly.Location))
$settings = [Mono.Cecil.ReaderParameters]::new(); $settings.AssemblyResolver = $resolver
$all = foreach ($f in Get-ChildItem (Join-Path $root 'BepInEx\interop') -Filter *.dll | Where-Object Name -match '^(Assembly-CSharp|Game\.)') {
    $queue = [Collections.Generic.Queue[object]]::new(); foreach ($t in [Mono.Cecil.ModuleDefinition]::ReadModule($f.FullName, $settings).Types) { $queue.Enqueue($t) }
    while ($queue.Count) { $t = $queue.Dequeue(); $t; foreach ($n in $t.NestedTypes) { $queue.Enqueue($n) } } }
$basic = @{ Boolean = 1; Byte = 1; SByte = 1; Char = 2; Int16 = 2; UInt16 = 2; Int32 = 4; UInt32 = 4; Single = 4; Int64 = 8; UInt64 = 8; Double = 8; IntPtr = 8; UIntPtr = 8; Void = 0 }
function Size($r, [int]$depth = 0) {
    if ($r.IsByReference -or $r.IsPointer -or $r.IsArray -or $r.IsGenericParameter) { return 8 }
    if ($basic.ContainsKey($r.Name) -and $r.Namespace -eq 'System') { return $basic[$r.Name] }
    $d = try { $r.Resolve() } catch { $null }
    if (!$d -or $depth -gt 6) { return $(if ($r.IsValueType) { -1 } else { 8 }) }
    if ($d.IsEnum) { return 4 }
    if (!$d.IsValueType) { return $(if ($d.BaseType -and $d.BaseType.FullName -eq 'Il2CppSystem.ValueType') { -1 } else { 8 }) }   # a wrapped game struct
    if ($d.IsExplicitLayout) { $top = 0; foreach ($f in $d.Fields) { if (!$f.IsStatic) { $s = Size $f.FieldType ($depth + 1); if ($s -lt 0) { return -1 }; $top = [math]::Max($top, $f.Offset + $s) } }; return $top }
    $sum = 0; foreach ($f in $d.Fields) { if (!$f.IsStatic) { $s = Size $f.FieldType ($depth + 1); if ($s -lt 0) { return -1 }; $sum += $s } }; $sum
}
function Line($m) {
    $risk = foreach ($p in $m.Parameters) { $s = Size $p.ParameterType; if ($s -gt 8) { "$($p.Name) is a $s-byte struct" } elseif ($s -lt 0) { "$($p.Name) is a struct of unknown size" } }
    if ($m.Name -eq 'OnReaction' -and $m.DeclaringType.Name -eq 'CharacterBehaviour') { $risk = 'crashed both games when patched' }
    "$($m.ReturnType.Name) $($m.Name)($(($m.Parameters | ForEach-Object { "$($_.ParameterType.Name) $($_.Name)" }) -join ', '))$(if ($m.IsStatic) { ' static' })$(if ($m.IsVirtual) { ' virtual' })$(if ($risk) { "   !! DO NOT PATCH: $($risk -join '; ')" })"
}
$own = { $_.Name -notmatch '^(get_|set_|\.c|<)|_Injected$|^(NativeFieldInfoPtr|NativeMethodInfoPtr)' }
if ($Find) {
    $hits = foreach ($t in $all) { foreach ($m in $t.Methods | Where-Object $own | Where-Object Name -match $Find) { "$($t.FullName): $(Line $m)" }; foreach ($p in $t.Properties | Where-Object Name -match $Find) { "$($t.FullName): $($p.PropertyType.Name) $($p.Name)" } }
    "$(@($hits).Count) members match '$Find'"; $hits | Select-Object -First 60; exit }
$found = @($all | Where-Object { $_.Name -eq $Type -or $_.FullName -eq $Type }); if (!$found) { "no type $Type. Similar: $((($all | Where-Object Name -match ([regex]::Escape($Type))).FullName | Select-Object -First 15) -join ', ')"; exit 1 }
foreach ($t in $found) {
    "$($t.FullName) : $($t.BaseType.Name)   [$($t.Module.Name)]"
    if ($t.IsEnum) { "  $(($t.Fields | Where-Object HasConstant | ForEach-Object { "$($_.Name)=$($_.Constant)" }) -join ', ')"; continue }
    $t.Fields | Where-Object { !$_.IsStatic -and $_.IsPublic -and $_.Name -match $Grep } | ForEach-Object { "  field $($_.FieldType.Name) $($_.Name)" }
    $t.Properties | Where-Object Name -match $Grep | ForEach-Object { "  $($_.PropertyType.Name) $($_.Name)" }
    $t.Methods | Where-Object $own | Where-Object Name -match $Grep | ForEach-Object { "  $(Line $_)" }
    $kids = @($t.NestedTypes | Where-Object Name -notmatch '^(<|MethodInfoStoreGeneric)' | ForEach-Object Name); if ($kids) { "  nested: $($kids -join ', ')" }
}
