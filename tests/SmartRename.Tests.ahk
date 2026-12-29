#Requires AutoHotkey v2.0
#Warn All, StdOut
OnError(RenameTestFailure)
RenameTestFailure(problem, *) {
    FileAppend("FAIL " problem.Message " at " problem.File ":" problem.Line "`n", "*")
    ExitApp(1)
}
#Include ..\Lib\Radify\Radify.ahk
#Include ..\Modules\smartRename.ahk
opts := Map("separator","Space","strategy","Balanced","parent",false,"protected","UAE,EN,SKU,OL","find","[X]","replace","")
Assert(value, message) {
    if !value
        throw Error(message)
}
Assert(UA_SR_Transform("nova_16s_Pro_FINAL", "", "simplify", opts) == "nova 16s Pro", "simplify")
Assert(UA_SR_Transform("Poster__[X]", "", "replace", opts) == "Poster__", "literal replace")
Assert(!UA_SR_ValidLeaf("CON.txt"), "reserved name")
Assert(UA_SR_ValidLeaf("Poster [1].pdf"), "literal brackets")
Assert(!UA_SR_ValidLeaf("..\bad"), "path escape")
Assert(UA_SR_Transform("UAE__EN__nova16s", "", "clean", opts) == "UAE EN nova16s", "clean")
Assert(UA_SR_Transform("nova_16s_1920x1080_v2", "", "simplify", opts) == "nova 16s", "metadata suffix")
Assert(UA_SR_Transform("Front Back Front", "", "simplify", opts) == "Front Back Front", "non-adjacent words retained")
Assert(UA_SR_Transform("Poster Poster", "", "simplify", opts) == "Poster", "adjacent duplicate")
opts["parent"] := true
Assert(UA_SR_Transform("Action Movies", "Movies", "simplify", opts) == "Action", "partial parent match")
Assert(UA_SR_Transform("Action-Movies", "Movies", "simplify", opts) == "Action", "hyphen parent match")
Assert(UA_SR_Transform("Movies-2026", "Movies", "simplify", opts) == "2026", "partial cleanup beside a year")
Assert(UA_SR_Transform("Movies.SM-A546E", "Movies", "simplify", opts) == "SM-A546E", "partial cleanup beside model code")
Assert(UA_SR_Transform("Movies Poster", "Action Movies", "simplify", opts) == "Poster", "partial parent folder phrase")
Assert(UA_SR_Transform("Action.MOVIES", "Action Movies Archive", "simplify", opts) == "Action.MOVIES", "never empty")
Assert(UA_SR_Transform("Movies2 Action", "Movies", "simplify", opts) == "Movies2 Action", "model protected")
Assert(UA_SR_Transform("Movies Action", "Movie", "simplify", opts) == "Movies Action", "whole word only")
parts := UA_SR_NameParts({path:"C:\Assets\Action Movies\Movies Trailer.mp4", folder:false})
Assert(parts.parentName == "Action Movies" && parts.stem == "Movies Trailer" && parts.ext == "mp4", "original immediate parent")
Assert(UA_SR_Transform(parts.stem, parts.parentName, "simplify", opts) == "Trailer", "actual path parent cleanup")
parts := UA_SR_NameParts({path:"D:\Movies\Action\Movies Trailer.mp4", folder:false})
Assert(parts.ancestorNames == "Movies\Action", "all ancestor names, no drive")
Assert(UA_SR_Transform(parts.stem, parts.ancestorNames, "simplify", opts) == "Trailer", "ancestor cleanup beyond immediate parent")
parts := UA_SR_NameParts({path:"D:\Movies\Action\Action-Movies Trailer.mp4", folder:false})
Assert(UA_SR_Transform(parts.stem, parts.ancestorNames, "simplify", opts) == "Trailer", "multiple ancestor words")
Assert(UA_SR_AncestorNames("\\server\share\Movies\Action") == "Movies\Action", "UNC root excluded")
Assert(UA_SR_AncestorNames("\\server\share") == "", "UNC root without folders")
Assert(UA_SR_AncestorNames("D:\") == "", "drive root excluded")
Assert(UA_SR_AncestorNames("\\?\D:\Movies\Action") == "Movies\Action", "extended drive root excluded")
Assert(UA_SR_AncestorNames("\\?\UNC\server\share\Movies") == "Movies", "extended UNC root excluded")
Assert(UA_SR_Transform("Movies", "Movies\Action", "simplify", opts) == "Movies", "never empty after path cleanup")
parts := UA_SR_NameParts({path:"C:\Assets\Movies.Archive\Action Movies", folder:true})
Assert(parts.parentName == "Movies.Archive" && parts.stem == "Action Movies" && parts.ext == "", "folder path cleanup")
Assert(UA_SR_Transform(parts.stem, parts.parentName, "simplify", opts) == "Action", "folder parent cleanup")
opts["strategy"] := "Clean"
Assert(UA_SR_Transform("ACTION_movies", "Movies", "simplify", opts) == "ACTION", "parent cleanup independent of strategy")
opts["strategy"] := "Balanced"
opts["parent"] := false
opts["remove"] := "Draft Copy, Movies"
Assert(UA_SR_Transform("Action-Movies Draft Copy UAE", "", "simplify", opts) == "Action UAE", "custom removals")
opts["protected"] := "UAE,EN,SKU,OL,Movies"
Assert(UA_SR_Transform("Action-Movies", "", "simplify", opts) == "Action-Movies", "protected priority")
opts["remove"] := ""
opts["strategy"] := "Light"
Assert(UA_SR_Transform("Poster Poster FINAL", "", "simplify", opts) == "Poster FINAL", "Light strategy")
Assert(UA_SR_Strategy("Clean") = "Light", "legacy clean migrates")
opts["addText"] := "NEW "
opts["addPosition"] := "Beginning"
Assert(UA_SR_Transform("Poster", "", "simplify", opts) == "NEW Poster", "prefix")
opts["addText"] := "-v1"
opts["addPosition"] := "End"
Assert(UA_SR_Transform("Poster", "", "simplify", opts) == "Poster-v1", "suffix")
opts["addText"] := "-"
opts["addPosition"] := "Character position"
opts["addIndex"] := "4"
Assert(UA_SR_Transform("Poster", "", "simplify", opts) == "Pos-ter", "character position")
opts["addText"] := "", opts["strategy"] := "Balanced", opts["parent"] := true
Assert(UA_SR_Transform("2026 Poster", "2026", "simplify", opts) == "2026 Poster", "retain numeric identifiers")
opts["parent"] := false, opts["strategy"] := "Aggressive"
Assert(UA_SR_Transform("Product Poster", "", "simplify", opts) == "Product Poster", "short title preserved")
Assert(UA_SR_Transform("2026-11-26", "", "simplify", opts) == "2026-11-26", "date only preserved")
Assert(UA_SR_Transform("26_Nov_2026", "", "simplify", opts) == "26_Nov_2026", "month date preserved")
Assert(UA_SR_Transform("FINAL", "", "simplify", opts) == "FINAL", "single word preserved")
Assert(UA_SR_Transform("1920x1080", "", "simplify", opts) == "1920x1080", "resolution only preserved")
Assert(UA_SR_Transform("Huawei Product Poster 1920x1080 FINAL v3", "", "simplify", opts) == "Huawei Poster", "aggressive long name")
Assert(UA_SR_Transform("Poster--1080p--ver2", "", "simplify", opts) == "Poster", "repeated separators and recognized metadata")
Assert(UA_SR_Transform("SM-A546E---1080p----v2", "", "simplify", opts) == "SM-A546E", "long separators beside model code")
Assert(UA_SR_Transform("Poster SM-A546E", "", "simplify", opts) == "Poster SM-A546E", "hyphenated model preserved")
opts["ruleOverrides"] := "numbers=1,dates=1,brackets=1"
Assert(UA_SR_Transform("2026_11_26", "", "simplify", opts) == "2026_11_26", "date survives explicit advanced rules")
Assert(UA_SR_Transform("Poster 2026-11-26 123 (Draft)", "", "simplify", opts) == "Poster", "explicit metadata removal")
opts["ruleOverrides"] := "", opts["case"] := "Uppercase"
Assert(UA_SR_Transform("Poster nova16s", "", "simplify", opts) == "POSTER nova16s", "protected model casing")
opts["case"] := "Original", opts["separator"] := "Original", opts["strategy"] := "Light"
Assert(UA_SR_Transform("Poster_Poster_FINAL", "", "simplify", opts) == "Poster_FINAL", "original separator")
opts["separator"] := "Space"
Assert(InStr(UA_SR_CooldownMessage(30), "no request sent") != 0, "local cooldown distinguished from fresh HTTP response")
Assert(InStr(UA_SR_CooldownMessage(30), "30s") != 0, "cooldown reports remaining seconds")
Assert(UA_SR_SourceWord("测试文件", "zh-CN") && !UA_SR_SourceWord("CounterDisplay", "zh-CN"), "Chinese source skips English")
Assert(UA_SR_SourceWord("ポスター", "ja") && UA_SR_SourceWord("포스터", "ko"), "source script recognition")
Assert(UA_SR_CacheKey("测试", "zh-CN", "en") != UA_SR_CacheKey("测试", "zh-CN", "fr"), "cache separates target languages")
Assert(UA_SR_CacheKey("测试", "zh-CN", "en") != UA_SR_CacheKey("测试", "ja", "en"), "cache separates source languages")
Assert(UA_SR_DecodeEntities("A&amp;B &#x41; &#39;") == "A&B A '", "HTML response entities decoded")
Assert(UA_SR_MyMemoryResponse('{"responseStatus":200,"responseData":{"translatedText":"Test file"},"quotaFinished":false}') = "Test file", "parse successful MyMemory response")
quotaRejected := false
try UA_SR_MyMemoryResponse('{"responseStatus":403,"responseDetails":"daily limit","quotaFinished":true}')
catch UA_SR_QuotaError
    quotaRejected := true
Assert(quotaRejected, "quota warning must never become filename")
UA_SR_CacheLoaded := true
UA_SR_CacheRemember(UA_SR_CacheKey("测试文件", "zh-CN", "en"), "Test file", false)
Assert(UA_SR_Translate("nova_测试文件_UAE", Map("sourceLanguage","zh-CN","language","en","protected","UAE"), (*) => 0, Map()) = "nova_Test file_UAE", "cached phrase preserves surrounding English without network")
testRoot := A_Temp "\UA-SmartRename-Test-" A_TickCount "-" Random(100000, 999999)
DirCreate(testRoot "\Parent\Child")
try {
    FileAppend("one", testRoot "\Parent\Child\one.txt")
    FileAppend("two", testRoot "\Parent\Child\two.txt")
    items := UA_SR_Collect([testRoot "\Parent", testRoot "\Parent\Child"], "Both", false, (*) => 0)
    Assert(items.Length = 2 && items[1].path == testRoot "\Parent\Child", "explicit shallow child before parent")
    items := UA_SR_Collect([testRoot "\Parent\Child", testRoot "\Parent"], "Both", true, (*) => 0)
    Assert(items.Length = 4 && items[4].path == testRoot "\Parent", "recursive overlap dedup and ordering")
    parentPath := testRoot "\Parent\Child"
    rows := [
        {path:parentPath "\one.txt", parent:parentPath, original:"one.txt", name:"same.txt", enabled:true, error:"", status:"", dest:""},
        {path:parentPath "\two.txt", parent:parentPath, original:"two.txt", name:"SAME.txt", enabled:true, error:"", status:"", dest:""}
    ]
    UA_SR_Validate(rows)
    Assert(rows[1].status = "Duplicate target" && rows[2].status = "Duplicate target", "case insensitive duplicate target")
    rows[2].enabled := false
    UA_SR_Validate(rows)
    Assert(rows[1].status = "Ready" && rows[2].status = "Excluded", "excluded target no longer conflicts")
    UA_SR_Move(rows[1].path, rows[1].dest)
    Assert(FileExist(parentPath "\same.txt") && !FileExist(parentPath "\one.txt"), "move result")
    UA_SR_Move(rows[1].dest, rows[1].path)
    Assert(FileExist(parentPath "\one.txt"), "reverse move")
} finally {
    DirDelete(testRoot, true)
}
ExitApp(0)
