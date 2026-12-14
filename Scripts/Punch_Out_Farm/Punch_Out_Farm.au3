#cs
;;; Punch Out Farmer = Created by MrDomRocks
; Hard Mode and Normal Mode
: Punch and Run
#ce
#RequireAdmin

; === Initialization (must run before GUI/control creation for OnEvent handlers) ===
Opt("GUIOnEventMode", True)
Opt("GUICloseOnESC", False)
Opt("ExpandVarStrings", 1)

#Region Includes
#include "..\..\API\_GwAu3.au3"
#include "GwAu3_AddOns_Punch_Out_Farm.au3"
#include "GUI_Punch_Out_Farm.au3"
#include "..\..\API\Plugins\UtilityAI\_UtilityAI.au3"
#include "Security.au3"
#include "PunchOut_Launcher.au3"
#include "GwAu3_PunchOut_GUI_Logic.au3"
#EndRegion Includes

#Region Global Constants & Variables
; === Bot Settings ===
Global Const $BotTitle = "Punch Out Farmer by MrDomRocks"
Global $ProcessID = ""
Global $BotRunning = False
Global $Bot_Core_Initialized = False
Global $g_s_MainCharName = ""

; === Map & Quest Constants ===
Global Const $MAP_ID_GUUNAR = 644
Global Const $MAP_ID_EoTN = 642
Global Const $MAP_ID_MERCHANT_OUTPOST = 675
Global Const $MAP_ID_SURVIVOR_ESCAPE = $MAP_ID_MERCHANT_OUTPOST ; Boreal Station (675)
Global Const $MERCHANT_NPC_ID = 21
Global Const $FRONIS_QUEST = 856
Global Const $MAP_ID_FRONIS = 704
; Explicit International district; avoid stale region/language memory reads in travel requests.
Global Const $PUNCH_TRAVEL_REGION = -2
Global Const $PUNCH_TRAVEL_LANGUAGE = 0
Global Const $PUNCH_TRAVEL_DISTRICT = 0
Global Const $PUNCH_TRAVEL_TIMEOUT_MS = 30000
Global Const $QuestStateIncomplete = 0x000000001
Global Const $QuestStateComplete = 0x000000003

; === Dialog IDs ===
Global Const $Dialog_Intro = 0x835803
Global Const $Dialog_AcceptQuest = 0x835801
Global Const $Dialog_Enter = 0x85
Global Const $Dialog_Accept = 0x835807

; === Skill & Stats ===
Global Const $intAdrenaline[7] = [0, 0, 0, 100, 250, 175, 0]
Global $g_i_Runs = 0
Global $g_i_Successes = 0
Global $g_i_Fails = 0
Global $g_i_Ales = 0
Global $g_b_PunchAbortRun = False
Global Const $PUNCH_COMBAT_RANGE = 2200
Global Const $PUNCH_KO_MAX_ENERGY = 60 ; emergency exit at this maximum energy, regardless of HP
Global Const $PUNCH_KO_SKILL_ID = 2343 ; STAND UP!
Global Const $PUNCH_KO_PULSE_MS = 30 ; minimum spacing between recovery API requests
Global Const $PUNCH_KO_BURST_COUNT = 12 ; repeated presses, no extra inter-burst pause
Global Const $PUNCH_KO_STANDING_MS = 350 ; tolerate short knockdown flag flickers
Global Const $PUNCH_KILROY_RANGE = 1250
Global Const $PUNCH_KILROY_MOVE_RANGE = 1050 ; buffer for movement and latency
Global Const $PUNCH_KILROY_MODEL = 6226 ; Kilroy dungeon model ID
Global Const $PUNCH_STUCK_MS = 1800
Global Const $PUNCH_STUCK_MIN_MOVE = 45
Global Const $PUNCH_STUCK_MAX_ATTEMPTS = 4
Global $g_i_KilroyAgent = 0, $g_i_KilroyModel = 0
Global $g_b_KilroyLeash = False, $g_b_FinalBossDefeated = False
Global $g_b_FinalEncounter = False
Global $g_i_PunchConfirmedKills = 0
Global $g_b_PunchMerchantDone = False
Global $g_i_StartTime = TimerInit()
Global $g_h_EditText = $ConsoleEdit ; Link to GUI control

; Saved accounts stay on the Characters tab. The dropdown lists running clients.
GUI_LoadCharacterList()
PunchOut_RefreshClients()
#EndRegion Global Constants & Variables

#Region Event Handlers
; =================================================================================================
; GUI Event Handlers
; Functions related to GUI interaction (Start/Stop, Refresh, Close)
; =================================================================================================

GUISetOnEvent($GUI_EVENT_CLOSE, "CloseBot", $Form1)
GUICtrlSetOnEvent($Start, "ToggleBot")
GUICtrlSetOnEvent($gRefreshButton, "PunchOut_RefreshClients")
GUICtrlSetOnEvent($gHardModeCheckbox, "OnHardModeToggle")
GUICtrlSetOnEvent($gRenderingCheckbox, "OnRenderingToggle")

; Registered Characters Events
GUICtrlSetOnEvent($g_i_CtrlID_Button_Add, "GUI_Main_OnAdd")
GUICtrlSetOnEvent($g_i_CtrlID_Button_Edit, "GUI_Main_OnEdit")
GUICtrlSetOnEvent($g_i_CtrlID_Button_Remove, "GUI_Main_OnRemove")

Func PunchOut_RefreshClients()
    Local $sNames = Scanner_GetLoggedCharNames()
    Local $sCurrent = GUICtrlRead($CharacterChoiceCombo)
    GUICtrlSetData($CharacterChoiceCombo, "")

    If $sNames = "" Then
        Update("No Guild Wars clients found. Log in, then click Refresh.")
        Return
    EndIf

    Local $aNames = StringSplit($sNames, "|", 2)
    Local $sDefault = $aNames[0]
    If $sCurrent <> "" Then
        For $i = 0 To UBound($aNames) - 1
            If $aNames[$i] = $sCurrent Then
                $sDefault = $sCurrent
                ExitLoop
            EndIf
        Next
    EndIf

    GUICtrlSetData($CharacterChoiceCombo, $sNames, $sDefault)
    Update("Clients: " & $sNames)
EndFunc

Func PunchOut_SetRunControls($bEnabled)
    Local $iState = $bEnabled ? $GUI_ENABLE : $GUI_DISABLE
    GUICtrlSetState($CharacterChoiceCombo, $iState)
    GUICtrlSetState($gRefreshButton, $iState)
    GUICtrlSetState($gSurvivorCheckbox, $iState)
    GUICtrlSetState($gUseScrollCheckbox, $iState)
EndFunc

Func ToggleBot()
    If Not $BotRunning Then
        Local $sChar = GUICtrlRead($CharacterChoiceCombo)
        If $sChar = "" Then
            MsgBox(0, "Error", "Select a character from the dropdown." & @CRLF & "Click Refresh if your client is not listed.")
            Return
        EndIf

        If Not $Bot_Core_Initialized Then
            If Core_Initialize($sChar, True) = 0 Then
                MsgBox(0, "Error", "Could not find a Guild Wars client with a character named '" & $sChar & "'.")
                Return
            EndIf

            $Bot_Core_Initialized = True
            $g_s_MainCharName = $sChar
            WinSetTitle($Form1, "", $BotTitle & " - " & $sChar)

            If Not PunchOut_AutoEnterSelectedCharacter($sChar) Then Return
        EndIf

        If GUICtrlRead($gSurvivorCheckbox) = $GUI_CHECKED Then
            Update("Survivor title mode enabled.")
        EndIf

        $BotRunning = True
        GUICtrlSetData($Start, "Pause")
        PunchOut_SetRunControls(False)
        Update("BotStarted")
    Else
        $BotRunning = False
        GUICtrlSetData($Start, "Start")
        PunchOut_SetRunControls(True)
        Update("Paused")
    EndIf
EndFunc

Func CloseBot()
    Exit
EndFunc

Func OnHardModeToggle()
    If GUICtrlRead($gHardModeCheckbox) = $GUI_CHECKED Then
        MsgBox(64, "Hard Mode Advice", "For best performance your character should have:" & @CRLF & _
        "5x Stalwart Insignias" & @CRLF & _
        "Secondary Profession Assassin for Dagger Mastery" & @CRLF & _
        "Thunderfist Brass Knuckles with Sundering or Furious Mods" & @CRLF & _
        "Dagger Handle of Shelter" & @CRLF & _
        "Brawn over Brains Inscription")
    EndIf
EndFunc

Func OnRenderingToggle()
    If GUICtrlRead($gRenderingCheckbox) = $GUI_CHECKED Then
        Ui_DisableRendering()
        Update("Rendering Disabled")
    Else
        Ui_EnableRendering()
        Update("Rendering Enabled")
    EndIf
EndFunc
#EndRegion Event Handlers

#Region Main Loop
; =================================================================================================
; Main Logic Loop
; Handles state switching between Outpost and Instance
; =================================================================================================

While 1
    If $BotRunning Then
        MainBotLoop()
    EndIf
    Sleep(100) ; Reduce CPU usage
WEnd

Func MainBotLoop()
    UpdateGUIStats()
    If Map_GetInstanceInfo("Type") <> $GC_I_MAP_TYPE_LOADING Then Survivor_Display()
    If Not $BotRunning Then Return

    If Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then Return
    Local $l_i_CurrentMapID = Map_GetCharacterInfo("MapID")

    Switch $l_i_CurrentMapID
        Case $MAP_ID_GUUNAR
            HandleOutpost()
        Case $MAP_ID_FRONIS
            HandleInstance()
        Case Else
            Update("Traveling to Gunnar's Hold")
            PunchOut_TravelVerified($MAP_ID_GUUNAR)
        EndSwitch
EndFunc
#EndRegion Main Loop

#Region Outpost Logic
; =================================================================================================
; Outpost Logic
; Handles preparation, quest acceptance, and reward claiming
; =================================================================================================

; Queue the travel request directly using the current GwAu3 argument order.
; The return value is diagnostic only: successful queuing is not arrival.
Func PunchOut_SendTravel($a_i_MapID)
    Local $vResult = Map_MoveMap($a_i_MapID, $PUNCH_TRAVEL_REGION, $PUNCH_TRAVEL_DISTRICT, $PUNCH_TRAVEL_LANGUAGE)
    Local $iError = @error, $iExtended = @extended
    Return SetError($iError, $iExtended, $vResult)
EndFunc

Func PunchOut_TravelVerified($a_i_MapID)
    If Not $BotRunning Then Return False
    If Map_GetCharacterInfo("MapID") = $a_i_MapID And Map_GetInstanceInfo("IsOutpost") And Agent_GetAgentPtr(-2) <> 0 Then Return True
    Local $iFrom = Map_GetCharacterInfo("MapID")
    Local $iType = Map_GetInstanceInfo("Type")
    Local $iRegion = Map_GetCharacterInfo("Region"), $iLanguage = Map_GetCharacterInfo("Language")
    Local $vSend = PunchOut_SendTravel($a_i_MapID)
    Local $iError = @error, $iExtended = @extended
    Out("Travel request: from=" & $iFrom & " to=" & $a_i_MapID & " instance=" & $iType & " current region=" & $iRegion & " language=" & $iLanguage & " request region=" & $PUNCH_TRAVEL_REGION & " district=" & $PUNCH_TRAVEL_DISTRICT & " language=" & $PUNCH_TRAVEL_LANGUAGE & " send=" & String($vSend) & " error=" & $iError & " extended=" & $iExtended)
    Local $hStart = TimerInit(), $hLog = TimerInit(), $bLoading = False
    While $BotRunning And TimerDiff($hStart) < $PUNCH_TRAVEL_TIMEOUT_MS
        Local $iMap = Map_GetCharacterInfo("MapID")
        $iType = Map_GetInstanceInfo("Type")
        If $iType = $GC_I_MAP_TYPE_LOADING Then $bLoading = True
        If $iMap = $a_i_MapID And $iType = 0 And Agent_GetAgentPtr(-2) <> 0 Then
            Update("Travel confirmed: map=" & $iMap & " elapsed=" & Round(TimerDiff($hStart)) & "ms")
            Return True
        EndIf
        If TimerDiff($hLog) >= 2000 Then
            Out("Travel waiting: map=" & $iMap & " target=" & $a_i_MapID & " instance=" & $iType & " loading seen=" & $bLoading & " elapsed=" & Round(TimerDiff($hStart)) & "ms")
            $hLog = TimerInit()
        EndIf
        Sleep(100)
    WEnd
    If $BotRunning Then
        Update("Travel NOT confirmed: map=" & Map_GetCharacterInfo("MapID") & " target=" & $a_i_MapID & " instance=" & Map_GetInstanceInfo("Type") & " loading seen=" & $bLoading & ". Pausing to prevent invalid actions.")
        ToggleBot()
    EndIf
    Return False
EndFunc

Func HandleOutpost()
    ; Update("Handling Outpost Logic")

    ; Hard Mode Logic
    Local $bHardMode = (GUICtrlRead($gHardModeCheckbox) = $GUI_CHECKED)
    Local $bCurrentHM = Party_GetPartyContextInfo("IsHardMode")

    If $bHardMode And Not $bCurrentHM Then
        Update("Switching to Hard Mode")
        Game_SwitchMode(1)
        Sleep(3000) ; Wait for switch
    ElseIf Not $bHardMode And $bCurrentHM Then
        Update("Switching to Normal Mode")
        Game_SwitchMode(0)
        Sleep(3000) ; Wait for switch
    EndIf

    If CheckBagsFull() And Not $g_b_PunchMerchantDone Then
        HandleMerchant()
        Return ; let the main loop re-check map and loading state after travel
    EndIf

    ; 1. Approach the actual NPC, not just the fixed waypoint.
    Local $l_f_KilroyX = 17341.00
    Local $l_f_KilroyY = -4796.00
    If Not PunchOut_ApproachKilroy($l_f_KilroyX, $l_f_KilroyY) Then Return
    If Not $BotRunning Or Map_GetCharacterInfo("MapID") <> $MAP_ID_GUUNAR Then Return

    Update("Preparing for Quest")

    ; 2. Leave Party
    Party_KickAllHeroes()

    ; 3. Check Quest State
    Local $l_i_QuestState = Quest_GetQuestInfo($FRONIS_QUEST, "LogState")
    ; Update("Quest State: " & $l_i_QuestState)

    If $l_i_QuestState = $QuestStateComplete Then
        Update("Quest Completed - Claiming Reward")
        Local $KilroyID = GetNearestNPC($l_f_KilroyX, $l_f_KilroyY)
        If $KilroyID <> 0 Then
            Agent_ChangeTarget($KilroyID)
            Agent_GoNPC($KilroyID)
            Sleep(500)
            Game_Dialog($Dialog_Intro) ; Open dialog
            Sleep(500)
        EndIf
        ClaimReward()
        Return ; Restart logic
    EndIf

    ; 4. Handle Quest/Dialog Logic
    If Not EnterInstance($FRONIS_QUEST) Then
        Update("Failed to enter instance, retrying...")
        Sleep(1000)
    Else
        ; Wait for map change
        Update("Waiting for instance entry...")
        Local $timer = TimerInit()
        While Map_GetCharacterInfo("MapID") = $MAP_ID_GUUNAR
            Sleep(500)
            If TimerDiff($timer) > 15000 Then ExitLoop
        WEnd
    EndIf
EndFunc

; Outpost-only approach: allow the NPC interaction to route around obstacles.
; Never advance to quest dialogs unless the actual NPC is in range.
Func PunchOut_ApproachKilroy($a_f_X, $a_f_Y)
    Local $hStart = TimerInit(), $hMove = 0, $hLog = 0
    Local $iNPC = 0, $iLastNPC = 0, $fDistance = 0
    Update("Moving to Kilroy...")
    While $BotRunning
        If Map_GetCharacterInfo("MapID") <> $MAP_ID_GUUNAR Or Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then Return False
        If Agent_GetAgentPtr(-2) = 0 Then
            If TimerDiff($hStart) >= 20000 Then ExitLoop
            Sleep(100)
            ContinueLoop
        EndIf
        $iNPC = GetNearestNPC($a_f_X, $a_f_Y)
        If $iNPC > 0 Then
            $fDistance = Agent_GetDistance($iNPC, -2)
            If $fDistance <= 250 Then
                Out("Kilroy reached: agent=" & $iNPC & " distance=" & Round($fDistance))
                Return True
            EndIf
        Else
            $fDistance = Agent_GetDistanceToXY($a_f_X, $a_f_Y)
        EndIf
        If $hLog = 0 Or TimerDiff($hLog) >= 2000 Then
            Out("Kilroy approach: NPC=" & $iNPC & " distance=" & Round($fDistance) & " player=" & Round(Agent_GetAgentInfo(-2, "X"), 2) & "," & Round(Agent_GetAgentInfo(-2, "Y"), 2) & " plane=" & Agent_GetAgentInfo(-2, "Plane"))
            $hLog = TimerInit()
        EndIf
        If TimerDiff($hStart) >= 20000 Then ExitLoop
        If $hMove = 0 Or $iNPC <> $iLastNPC Or TimerDiff($hMove) >= 2000 Then
            If $iNPC > 0 Then
                Agent_ChangeTarget($iNPC)
                Agent_GoNPC($iNPC)
            ElseIf $fDistance > 250 Then
                ; Standard outpost move uses layer 0, not the player's current plane.
                Map_Move($a_f_X, $a_f_Y, 0)
            EndIf
            $hMove = TimerInit()
            $iLastNPC = $iNPC
        EndIf
        Sleep(100)
    WEnd
    If $BotRunning Then
        ToggleBot()
        Update("Kilroy approach timed out: NPC=" & $iNPC & " distance=" & Round($fDistance) & ". Check the character position and NPC, then restart.")
    EndIf
    Return False
EndFunc

Func EnterInstance($QuestID)
    Local $l_f_KilroyX = 17341.00
    Local $l_f_KilroyY = -4796.00

    Local $KilroyID = GetNearestNPC($l_f_KilroyX, $l_f_KilroyY)
    If $KilroyID = 0 Then
        Update("Kilroy not found!")
        Return False
    EndIf

    Agent_ChangeTarget($KilroyID)
    Agent_GoNPC($KilroyID)
    Sleep(1000)

    Update("Accepting Quest...")
    ; 1. Intro Dialog
    Game_Dialog($Dialog_Intro)
    Sleep(500)

    ; 2. Accept Quest
    Game_Dialog($Dialog_AcceptQuest)
    Update("Quest Accepted")
    Sleep(500)

    ; 3. Enter Instance
    Game_Dialog($Dialog_Enter)
    Sleep(1000)

    Return True
EndFunc
#EndRegion Outpost Logic

#Region Claim Reward Logic
Func ClaimReward()
    Game_Dialog($Dialog_Accept)
    Sleep(1000)
    Update("Reward accepted. Traveling to merchant outpost...")
    If Not PunchOut_TravelVerified($MAP_ID_MERCHANT_OUTPOST) Then Return
    Sleep(1000)
    Update("Returning to Gunnar's Hold...")
    If Not PunchOut_TravelVerified($MAP_ID_GUUNAR) Then Return
EndFunc
#EndRegion Claim Reward Logic

#Region Merchant Logic
; Inventory bags used by identify/sell (Backpack, Belt Pouch, Bag 1, Bag 2).
; Uses Item_GetBagItemArray / Item_GetInventoryArray so bag scanning matches current GwAu3.
Func PunchOut_InventoryBags()
    Local $l_ai_Bags[4] = [$GC_I_INVENTORY_BACKPACK, $GC_I_INVENTORY_BELT_POUCH, $GC_I_INVENTORY_BAG1, $GC_I_INVENTORY_BAG2]
    Return $l_ai_Bags
EndFunc

Func PunchOut_IsKeepItem($a_i_ModelID, $a_i_Type = 0)
    If $a_i_Type = $GC_I_TYPE_KIT Then Return True
    If $a_i_Type = $GC_I_TYPE_SCROLL Then Return True
    If $a_i_ModelID = $GC_I_MODELID_IDENTIFICATION_KIT Then Return True
    If $a_i_ModelID = $GC_I_MODELID_SUPERIOR_IDENTIFICATION_KIT Then Return True
    If $a_i_ModelID = $ITEM_ID_Lockpicks Then Return True ; Lockpicks
    If $a_i_ModelID = 5585 Then Return True ; Dwarven Ale
    If $a_i_ModelID = 24593 Then Return True ; Aged Dwarven Ale
    Return False
EndFunc

Func PunchOut_ModById($a_p_Item, $a_s_Identifier)
    Local $l_ai_Return[2] = [0, 0]
    If Not IsPtr($a_p_Item) Then Return $l_ai_Return
    Local $l_s_Mods = StringTrimLeft(Item_GetModStruct($a_p_Item), 2)
    For $i = 0 To StringLen($l_s_Mods) / 8 - 2
        If StringMid($l_s_Mods, 8 * $i + 5, 4) = $a_s_Identifier Then
            $l_ai_Return[0] = Int("0x" & StringMid($l_s_Mods, 8 * $i + 1, 2))
            $l_ai_Return[1] = Int("0x" & StringMid($l_s_Mods, 8 * $i + 3, 2))
            ExitLoop
        EndIf
    Next
    Return $l_ai_Return
EndFunc

Func PunchOut_ItemReq($a_p_Item)
    Local $l_ai_Mod = PunchOut_ModById($a_p_Item, "9827")
    Return $l_ai_Mod[0]
EndFunc

Func PunchOut_ItemMaxDmg($a_p_Item)
    If Not IsPtr($a_p_Item) Then Return 0
    Local $l_s_Mods = Item_GetModStruct($a_p_Item)
    Local $l_i_Pos = StringInStr($l_s_Mods, "A8A7")
    If $l_i_Pos = 0 Then $l_i_Pos = StringInStr($l_s_Mods, "C867")
    If $l_i_Pos = 0 Then $l_i_Pos = StringInStr($l_s_Mods, "B8A7")
    If $l_i_Pos = 0 Then Return 0
    Return Int("0x" & StringMid($l_s_Mods, $l_i_Pos - 2, 2))
EndFunc

; Requirement 8 at the top damage roll for that weapon.
Func PunchOut_IsMaxQ8($a_p_Item, $a_i_Type)
    If PunchOut_ItemReq($a_p_Item) <> 8 Then Return False
    Local $l_i_Dmg = PunchOut_ItemMaxDmg($a_p_Item)
    Switch $a_i_Type
        Case $GC_I_TYPE_SPEAR
            Return $l_i_Dmg = 26
        Case $GC_I_TYPE_SCYTHE
            Return $l_i_Dmg = 40
        Case $GC_I_TYPE_OFFHAND
            Return $l_i_Dmg = 12
        Case $GC_I_TYPE_SWORD
            Return $l_i_Dmg = 22 Or $l_i_Dmg = 21
        Case $GC_I_TYPE_HAMMER
            Return $l_i_Dmg = 34
        Case $GC_I_TYPE_BOW
            Return $l_i_Dmg = 27
        Case $GC_I_TYPE_AXE
            Return $l_i_Dmg = 27
        Case $GC_I_TYPE_DAGGERS
            Return $l_i_Dmg = 16
        Case $GC_I_TYPE_SHIELD
            Return $l_i_Dmg = 16 Or $l_i_Dmg = 15
    EndSwitch
    Return False
EndFunc

; Gear that can actually be identified. Skipping trophies/kits/materials avoids
; Item_IdentifyItem waiting ~2.5s per item that will never become identified.
Func PunchOut_CanIdentifyItem($a_i_Type, $a_i_ModelID, $a_i_Rarity)
    If PunchOut_IsKeepItem($a_i_ModelID, $a_i_Type) Then Return False
    Switch $a_i_Type
        Case $GC_I_TYPE_KIT, $GC_I_TYPE_DYE, $GC_I_TYPE_MATERIAL_AND_ZCOINS, $GC_I_TYPE_GOLD_COINS, _
                $GC_I_TYPE_TROPHY, $GC_I_TYPE_TROPHY_2, $GC_I_TYPE_USABLE, $GC_I_TYPE_KEY, _
                $GC_I_TYPE_QUEST_ITEM, $GC_I_TYPE_BAG, $GC_I_TYPE_SCROLL, $GC_I_TYPE_PRESENT, _
                $GC_I_TYPE_MINIPET, $GC_I_TYPE_BOOKS
            Return False
    EndSwitch
    Switch $a_i_Rarity
        Case $GC_I_RARITY_WHITE, $GC_I_RARITY_BLUE, $GC_I_RARITY_PURPLE, $GC_I_RARITY_GOLD
            Return True
    EndSwitch
    Return False
EndFunc

Func PunchOut_ShouldSellItem($a_p_Item, $a_i_Type, $a_i_ModelID)
    If PunchOut_IsKeepItem($a_i_ModelID, $a_i_Type) Then Return False
    ; Dye shares a model ID across colors. Fail closed if the color cannot be read.
    If $a_i_ModelID = $ITEM_ID_Dyes Or $a_i_Type = $GC_I_TYPE_DYE Then
        If Not IsPtr($a_p_Item) Then Return False
        Local $iDyeColor = Item_GetItemInfoByPtr($a_p_Item, "ExtraID")
        If @error Or $iDyeColor <= 0 Then Return False
        If PunchOut_IsProtectedLoot($a_i_ModelID, $iDyeColor) Then Return False
        If $a_i_ModelID <> $ITEM_ID_Dyes Then Return False ; unexpected dye model
    EndIf
    If $a_i_Type = $GC_I_TYPE_QUEST_ITEM Or $a_i_Type = $GC_I_TYPE_GOLD_COINS Then Return False
    If PunchOut_IsMaxQ8($a_p_Item, $a_i_Type) Then Return False
    Return True
EndFunc

; Prefer a normal ID kit, fall back to superior. Uses Item_GetBagItemArray (GwAu3 bag-ptr update).
Func PunchOut_FindIdentificationKit()
    Local $l_p_Normal = 0
    Local $l_p_Superior = 0
    Local $l_ai_Bags = PunchOut_InventoryBags()
    For $bag In $l_ai_Bags
        Local $l_p_Bag = Item_GetBagPtr($bag)
        If $l_p_Bag = 0 Then ContinueLoop

        Local $l_ap_Items = Item_GetBagItemArray($l_p_Bag)
        If Not IsArray($l_ap_Items) Then ContinueLoop

        For $i = 1 To $l_ap_Items[0]
            Local $l_p_Item = $l_ap_Items[$i]
            If $l_p_Item = 0 Then ContinueLoop
            Local $l_i_ModelID = Item_GetItemInfoByPtr($l_p_Item, 'ModelID')
            If $l_i_ModelID = $GC_I_MODELID_IDENTIFICATION_KIT Then
                $l_p_Normal = $l_p_Item
            ElseIf $l_i_ModelID = $GC_I_MODELID_SUPERIOR_IDENTIFICATION_KIT Then
                $l_p_Superior = $l_p_Item
            EndIf
        Next
    Next
    If $l_p_Normal <> 0 Then Return $l_p_Normal
    Return $l_p_Superior
EndFunc

Func PunchOut_EnsureIdentificationKit()
    If PunchOut_FindIdentificationKit() <> 0 Then Return True
    Update("Buying ID Kit...")
    Merchant_BuyItem($GC_I_MODELID_IDENTIFICATION_KIT, 1)
    Sleep(1000)
    Return PunchOut_FindIdentificationKit() <> 0
EndFunc

Func CheckBagsFull()
    Local $l_i_EmptySlots = 0
    Local $l_ai_Bags = PunchOut_InventoryBags()
    For $bag In $l_ai_Bags
        Local $l_p_Bag = Item_GetBagPtr($bag)
        If $l_p_Bag = 0 Then ContinueLoop
        $l_i_EmptySlots += Item_GetBagInfo($l_p_Bag, "EmptySlots")
    Next
    ; Trigger if 4 or fewer slots are empty (Covering the "3-4 empty slots" requirement)
    Return ($l_i_EmptySlots <= 4)
EndFunc

Func HandleMerchant()
    $g_b_PunchMerchantDone = True
    Update("Bags full, going to merchant...")
    If Map_GetCharacterInfo("MapID") <> $MAP_ID_MERCHANT_OUTPOST Then
        If Not PunchOut_TravelVerified($MAP_ID_MERCHANT_OUTPOST) Then
            $g_b_PunchMerchantDone = False
            Return
        EndIf
        Sleep(1500)
    EndIf

    Local $l_f_MerchX = 7319.00
    Local $l_f_MerchY = -24874.00
    Local $MerchID = PunchOut_FindAgentByPlayerNumber($MERCHANT_NPC_ID)
    If $MerchID <> 0 Then
        $l_f_MerchX = Agent_GetAgentInfo($MerchID, "X")
        $l_f_MerchY = Agent_GetAgentInfo($MerchID, "Y")
    EndIf

    PunchOut_MoveToWait($l_f_MerchX, $l_f_MerchY, 150, 20000, 0)
    If $MerchID = 0 Then $MerchID = GetNearestNPC($l_f_MerchX, $l_f_MerchY)
    If $MerchID <> 0 Then
        Agent_ChangeTarget($MerchID)
        Agent_GoNPC($MerchID)
        Sleep(2000)

        PunchOut_EnsureIdentificationKit()
        IdentifyCycle()
        SellCycle()
        PunchOut_EnsureIdentificationKit()
    Else
        Update("Merchant not found!")
    EndIf

    Update("Returning to Gunnar's Hold...")
    If Not PunchOut_TravelVerified($MAP_ID_GUUNAR) Then Return
    Sleep(1500)
EndFunc

Func IdentifyCycle()
    Update("Identifying items...")
    If Not PunchOut_EnsureIdentificationKit() Then
        Update("No identification kit available")
        Return
    EndIf

    Local $l_av_Inventory = Item_GetInventoryArray()
    Local $l_i_Count = UBound($l_av_Inventory)
    For $i = 0 To $l_i_Count - 1
        If $l_av_Inventory[$i][$GC_I_INVENTORY_ISIDENTIFIED] Then ContinueLoop
        If Not PunchOut_CanIdentifyItem($l_av_Inventory[$i][$GC_I_INVENTORY_ITEMTYPE], $l_av_Inventory[$i][$GC_I_INVENTORY_MODELID], $l_av_Inventory[$i][$GC_I_INVENTORY_RARITY]) Then ContinueLoop

        If PunchOut_FindIdentificationKit() = 0 Then
            If Not PunchOut_EnsureIdentificationKit() Then
                Update("Ran out of identification kits")
                Return
            EndIf
        EndIf

        Item_IdentifyItem($l_av_Inventory[$i][$GC_I_INVENTORY_PTR], "Normal")
        Sleep(50)
    Next
EndFunc

Func SellCycle()
    Update("Selling items...")
    ; Re-read after identify so IsIdentified / rarity reflect kit results.
    Local $l_av_Inventory = Item_GetInventoryArray()
    Local $l_i_Count = UBound($l_av_Inventory)
    For $i = 0 To $l_i_Count - 1
        If PunchOut_ShouldSellItem($l_av_Inventory[$i][$GC_I_INVENTORY_PTR], $l_av_Inventory[$i][$GC_I_INVENTORY_ITEMTYPE], $l_av_Inventory[$i][$GC_I_INVENTORY_MODELID]) Then
            Merchant_SellItem($l_av_Inventory[$i][$GC_I_INVENTORY_PTR])
            Sleep(250)
        EndIf
    Next
EndFunc
#EndRegion Merchant Logic
; =================================================================================================
; Instance Logic
; Handles the main farming sequence inside Fronis Irontoe's Lair
; =================================================================================================

Func HandleInstance()
    RunPunchOutSequence()
EndFunc

Func RunPunchOutSequence()
    $g_b_PunchAbortRun = False
    $g_b_PunchMerchantDone = False
    $g_i_PunchConfirmedKills = 0
    $g_i_KilroyAgent = 0
    $g_i_KilroyModel = $PUNCH_KILROY_MODEL
    $g_b_KilroyLeash = True
    $g_b_FinalBossDefeated = False
    $g_b_FinalEncounter = False
    If PunchOut_EnergyFailsafe() Then Return
    If PunchOut_IsPunched() And Not PunchOut_RecoverFromPunch() Then Return
    If UseFarmScroll() Then
        If Not PunchOut_SafetyWait(1500) Then Return
    EndIf
    If PunchOut_EnergyFailsafe() Then Return

    ; Cache the brawling bar before engaging anything at the entrance.
    UAI_CacheSkillBar()

    ; Fight before moving past the first Ettin, then clear foes during approach.
    Update("Checking entrance for enemies")
    If Not PunchOut_ClearOrPause("entrance") Then Return
    If Not PunchOut_MoveToWait(-16919.56, -13485.12, 150, 25000, 0, $PUNCH_COMBAT_RANGE) Then
        PunchOut_PauseRoute("Entrance approach failed")
        Return
    EndIf
    If $g_b_PunchAbortRun Or Not $BotRunning Then Return
    If Not PunchOut_SafetyWait(500) Then Return
    Update("Fighting at start position")
    If Not PunchOut_ClearOrPause("start position") Then Return
    Update("Started")
    PickUpLoot()
    If $g_b_PunchAbortRun Or Not $BotRunning Then Return
    ; Stage at (24.59, -13727.36) before continuing toward boss 6745 (5116, -15128).
    Local $aWaypoints[11][2] = [ _
        [-15115.72, -15375.61], _
        [-11299.54, -16402.40], _
        [-7284.53, -16235.58], _
        [-4397.42, -16123.15], _
        [-1385.20, -14400.23], _
        [24.59, -13727.36], _
        [505.33, -14073.99], _
        [2959.12, -15991.76], _
        [5740.82, -15543.48], _
        [7157.02, -15755.44], _
        [12249.79, -16291.74]]

    For $i = 0 To UBound($aWaypoints) - 1
        ; The final two route segments must not depend on Kilroy continuing to move.
        If $i >= UBound($aWaypoints) - 2 Then PunchOut_BeginFinalEncounter("final route segment")
        Local $tX = $aWaypoints[$i][0]
        Local $tY = $aWaypoints[$i][1]

        ; Combat is checked before every movement command and before arrival.
        If Not PunchOut_MoveToWait($tX, $tY, 150, 25000, 0, $PUNCH_COMBAT_RANGE) Then
            PunchOut_PauseRoute("Waypoint " & ($i + 1) & " not cleared/reached")
            Return
        EndIf
        If Not PunchOut_ClearOrPause("waypoint " & ($i + 1)) Then Return

        ; Fail closed at the first encounter instead of running the rest of the route blind.
        If $i = 0 And $g_i_PunchConfirmedKills = 0 Then
            PunchOut_LogNearbyAgents()
            PunchOut_PauseRoute("First encounter: no confirmed foe defeated")
            Return
        EndIf
        PickUpLoot()
        If $g_b_PunchAbortRun Or Not $BotRunning Then Return

        ; Regenerate during the next movement segment instead of waiting for 95% HP.
        If PunchOut_IsPunched() And Not PunchOut_RecoverFromPunch() Then Return
    Next

    If Not PunchOut_SafetyWait(100) Then Return
    ; Finish the fight before issuing any chest movement or counting success.
    PunchOut_BeginFinalEncounter("end of route")
    Local $hFinal = TimerInit()
    While $BotRunning And Not $g_b_FinalBossDefeated
        If Not PunchOut_ClearOrPause("final encounter") Then Return
        Local $iFinalBoss = PunchOut_FindAgentByPlayerNumber(6741)
        If $iFinalBoss > 0 Then
            If Agent_GetAgentInfo($iFinalBoss, "IsDead") Or Agent_GetAgentInfo($iFinalBoss, "HP") <= 0 Then $g_b_FinalBossDefeated = True
        EndIf
        If $g_b_FinalBossDefeated Then ExitLoop
        If TimerDiff($hFinal) >= 10000 Then
            PunchOut_LogNearbyAgents()
            PunchOut_PauseRoute("Final boss 6741 not confirmed defeated")
            Return
        EndIf
        If Not PunchOut_SafetyWait(80) Then Return
    WEnd
    If Not $BotRunning Or Not $g_b_FinalBossDefeated Then Return
    $g_b_KilroyLeash = False
    Update("Opening final chest")

    ; Move to and interact with final signpost
    Local $l_i_SignpostID = GetNearestSignpostToCoords(13275, -16039)
    If $l_i_SignpostID <> 0 Then
        Update("Interacting with final signpost")
        If Not PunchOut_MoveToWait(Agent_GetAgentInfo($l_i_SignpostID, "X"), Agent_GetAgentInfo($l_i_SignpostID, "Y"), 100, 15000, 0, $PUNCH_COMBAT_RANGE) Then
            PunchOut_PauseRoute("Final chest approach failed")
            Return
        EndIf
        If Not PunchOut_ClearOrPause("final chest") Then Return
        Agent_ChangeTarget($l_i_SignpostID)

        If $g_b_PunchAbortRun Or Not $BotRunning Then Return
        ; Loot check at final signpost
        If Brawling_GetNextFoe(0, $PUNCH_COMBAT_RANGE) = 0 Then
            PickUpLoot()
        EndIf

        If Not PunchOut_SafetyWait(500) Then Return

        ; Keep trying to open chest until it's open (Gadget State changes)
        Local $l_timerChest = TimerInit()
        Do
            If Not $BotRunning Then Return
            If PunchOut_IsPunched() And Not PunchOut_RecoverFromPunch() Then Return
            Agent_GoSignpost($l_i_SignpostID)
            If Not PunchOut_SafetyWait(1000) Then Return
        Until TimerDiff($l_timerChest) > 5000
    Else
        Update("Signpost not found! Checking alternative location...")
    EndIf

    If Not PunchOut_SafetyWait(2000) Then Return
    Update("Fronis Instance Completed")
    Update("Picking up ale")

    ; Loop until no more relevant loot is found
    Local $l_timerLoot = TimerInit()
    While True
        If Not PunchOut_ClearOrPause("final loot") Then Return
        PickUpLoot(1500)
        If Not PunchOut_SafetyWait(500) Then Return

        ; Check if there is any lootable item left nearby
        Local $bLootLeft = False
        Local $lAgentArray = Item_GetItemArray()
        Local $maxitems = $lAgentArray[0]

        For $i = 1 To $maxitems
            Local $aItemPtr = $lAgentArray[$i]
            Local $iLootAgent = Item_GetItemInfoByPtr($aItemPtr, "AgentID")
            If $iLootAgent = 0 Then ContinueLoop
            If Brawling_GetDistance($iLootAgent, -2) > 1500 Then ContinueLoop
            If CanPickUp($aItemPtr) Then
                $bLootLeft = True
                ExitLoop
            EndIf
        Next

        If Not $bLootLeft Then ExitLoop
        If TimerDiff($l_timerLoot) > 10000 Then ExitLoop ; Safety timeout 10s
    WEnd

    If $g_b_PunchAbortRun Or Not $BotRunning Or PunchOut_EnergyFailsafe() Then Return
    If PunchOut_IsPunched() And Not PunchOut_RecoverFromPunch() Then Return

    $g_i_Runs += 1
    $g_i_Successes += 1
    $g_i_Ales += 1 ; Increment count (Assuming success)
    UpdateGUIStats()

    Update("Run complete. Resigning...")
    If Not PunchOut_TravelVerified($MAP_ID_GUUNAR) Then Return

    Sleep(5000)
EndFunc

#Region Helper Functions
; =================================================================================================
; Helper Functions
; General utility functions for finding targets, updating GUI, etc.
; =================================================================================================

; Final encounters must be allowed to finish even when Kilroy stops or dies.
Func PunchOut_BeginFinalEncounter($a_s_Reason)
    If $g_b_FinalEncounter Then Return
    $g_b_FinalEncounter = True
    $g_b_KilroyLeash = False
    Out("Final encounter: Kilroy leash released (" & $a_s_Reason & "). Combat priority unchanged.")
EndFunc

; Resolve Kilroy once per instance, retain the model and agent through death.
; Fronis has only one allied NPC (Kilroy). Never guess between multiple candidates.
Func PunchOut_GetKilroy()
    If Not $g_b_KilroyLeash Or Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return 0
    If $g_i_KilroyAgent > 0 And Agent_GetAgentPtr($g_i_KilroyAgent) <> 0 Then
        If Agent_GetAgentInfo($g_i_KilroyAgent, "PlayerNumber") = $g_i_KilroyModel Then Return $g_i_KilroyAgent
    EndIf
    Local $iCandidate = 0, $iCount = 0
    Local $pSelf = Agent_GetAgentPtr(-2)
    Local $iSelfModel = Agent_GetAgentInfo(-2, "PlayerNumber")
    For $i = 1 To Agent_GetMaxAgents()
        Local $pAgent = Agent_GetAgentPtr($i)
        If $pAgent = 0 Or $pAgent = $pSelf Then ContinueLoop
        If Agent_GetAgentInfo($i, "Type") <> $GC_I_AGENT_TYPE_LIVING Then ContinueLoop
        Local $iAllegiance = Agent_GetAgentInfo($i, "Allegiance")
        If $iAllegiance <> 1 And $iAllegiance <> 6 Then ContinueLoop
        Local $iModel = Agent_GetAgentInfo($i, "PlayerNumber")
        If $iModel <= 0 Or $iModel = $iSelfModel Then ContinueLoop
        If $g_i_KilroyModel > 0 And $iModel <> $g_i_KilroyModel Then ContinueLoop
        $iCandidate = $i
        $iCount += 1
        If $iCount > 1 Then Return 0
    Next
    If $iCount <> 1 Then Return 0
    $g_i_KilroyAgent = $iCandidate
    $g_i_KilroyModel = Agent_GetAgentInfo($iCandidate, "PlayerNumber")
    Out("Kilroy tracked: agent=" & $iCandidate & " model=" & $g_i_KilroyModel & " leash=" & $PUNCH_KILROY_RANGE)
    Return $iCandidate
EndFunc

; Candidate must be within Kilroy's leash, not merely within player scan range.
Func PunchOut_WithinKilroy($a_i_Agent, $a_i_Kilroy)
    If Not $g_b_KilroyLeash Or $a_i_Kilroy = 0 Then Return True
    Return Brawling_GetDistance($a_i_Agent, $a_i_Kilroy) <= $PUNCH_KILROY_RANGE
EndFunc

; Limit the destination to a point inside the moving leash. If outside the
; leash already, return toward Kilroy rather than commanding another chase.
Func PunchOut_LeashDestination(ByRef $a_f_X, ByRef $a_f_Y)
    Local $iKilroy = PunchOut_GetKilroy()
    If $iKilroy = 0 Then Return Not $g_b_KilroyLeash
    Local $kX = Agent_GetAgentInfo($iKilroy, "X"), $kY = Agent_GetAgentInfo($iKilroy, "Y")
    If Brawling_GetDistance(-2, $iKilroy) > $PUNCH_KILROY_RANGE Then
        $a_f_X = $kX
        $a_f_Y = $kY
        Return True
    EndIf
    ; Do not advance past a fallen Kilroy; fight the foes near him first.
    If Agent_GetAgentInfo($iKilroy, "IsDead") Or Agent_GetAgentInfo($iKilroy, "HP") <= 0 Then
        $a_f_X = $kX
        $a_f_Y = $kY
        Return True
    EndIf
    Local $fDist = Brawling_ComputeDistance($kX, $kY, $a_f_X, $a_f_Y)
    If $fDist > $PUNCH_KILROY_MOVE_RANGE Then
        $a_f_X = $kX + ($a_f_X - $kX) * $PUNCH_KILROY_MOVE_RANGE / $fDist
        $a_f_Y = $kY + ($a_f_Y - $kY) * $PUNCH_KILROY_MOVE_RANGE / $fDist
    EndIf
    Return True
EndFunc

Func PunchOut_PauseRoute($a_s_Reason)
    If Not $BotRunning Or $g_b_PunchAbortRun Then Return False
    If PunchOut_EnergyFailsafe() Then Return False
    If Map_GetCharacterInfo("MapID") = $MAP_ID_FRONIS And PunchOut_IsPunched() Then
        ; Recover first; do not travel or pause while knocked down below the cap.
        If Not PunchOut_RecoverFromPunch() Then Return False
        If PunchOut_EnergyFailsafe() Then Return False
    EndIf
    If Map_GetCharacterInfo("MapID") = $MAP_ID_FRONIS And Not PunchOut_IsPunched() Then
        Map_MoveLayer(Agent_GetAgentInfo(-2, "X"), Agent_GetAgentInfo(-2, "Y"), Agent_GetAgentInfo(-2, "Plane"))
    EndIf
    ToggleBot()
    Update("Route paused: " & $a_s_Reason)
    Return False
EndFunc

Func PunchOut_ClearOrPause($a_s_Where)
    If Brawling_ClearArea($PUNCH_COMBAT_RANGE) Then Return True
    Return PunchOut_PauseRoute("Combat failed at " & $a_s_Where)
EndFunc

Func PunchOut_LogNearbyAgents()
    Local $iMax = Agent_GetMaxAgents()
    For $i = 1 To $iMax
        If Agent_GetAgentPtr($i) = 0 Then ContinueLoop
        If Agent_GetAgentInfo($i, "Type") <> $GC_I_AGENT_TYPE_LIVING Then ContinueLoop
        Local $fDistance = Brawling_GetDistance($i, -2)
        If $fDistance > 3500 Then ContinueLoop
        Out("Nearby agent " & $i & " model=" & Agent_GetAgentInfo($i, "PlayerNumber") & " allegiance=" & Agent_GetAgentInfo($i, "Allegiance") & " HP=" & Agent_GetAgentInfo($i, "HP") & " dead=" & Agent_GetAgentInfo($i, "IsDead") & " distance=" & Round($fDistance))
    Next
EndFunc

Func PunchOut_IssueMove($a_f_X, $a_f_Y, $a_f_Randomize = 0)
    Local $l_f_X = $a_f_X
    Local $l_f_Y = $a_f_Y
    If $a_f_Randomize > 0 Then
        $l_f_X += Random(-$a_f_Randomize, $a_f_Randomize)
        $l_f_Y += Random(-$a_f_Randomize, $a_f_Randomize)
    EndIf
    Map_MoveLayer($l_f_X, $l_f_Y, Agent_GetAgentInfo(-2, "Plane"))
    Return True
EndFunc

; Short bounded detour. No recursive MoveToWait calls or movement while KO.
; During route travel, yield immediately to combat; during a fight, keep its target.
Func PunchOut_DetourLeg($a_f_X, $a_f_Y, $a_f_AggroRange, $a_i_CombatTarget)
    If Not $BotRunning Or $g_b_PunchAbortRun Or Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
    If PunchOut_EnergyFailsafe() Then Return False
    If PunchOut_IsPunched() Or Brawling_IsCasting() Then Return False
    If $g_b_KilroyLeash And Not PunchOut_LeashDestination($a_f_X, $a_f_Y) Then Return False
    If Agent_GetDistanceToXY($a_f_X, $a_f_Y) < 80 Then Return True
    If $a_i_CombatTarget > 0 Then
        If Not Brawling_IsValidFoe($a_i_CombatTarget, 0) Then Return False
    ElseIf $a_f_AggroRange > 0 And Brawling_GetNextFoe(0, $a_f_AggroRange) > 0 Then
        Return False
    EndIf
    If PunchOut_EnergyFailsafe() Or PunchOut_IsPunched() Then Return False
    Map_MoveLayer($a_f_X, $a_f_Y, Agent_GetAgentInfo(-2, "Plane"))
    Local $hLeg = TimerInit()
    While TimerDiff($hLeg) < 1100
        If Not $BotRunning Or $g_b_PunchAbortRun Or Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
        If PunchOut_EnergyFailsafe() Then Return False
        If PunchOut_IsPunched() Or Brawling_IsCasting() Then Return False
        If $a_i_CombatTarget > 0 Then
            If Not Brawling_IsValidFoe($a_i_CombatTarget, 0) Then Return False
        ElseIf $a_f_AggroRange > 0 And Brawling_GetNextFoe(0, $a_f_AggroRange) > 0 Then
            Return False
        EndIf
        If $g_b_KilroyLeash Then
            Local $iKilroy = PunchOut_GetKilroy()
            If $iKilroy = 0 Then Return False
            If Not PunchOut_WithinKilroy(-2, $iKilroy) Then Return False
        EndIf
        If Agent_GetDistanceToXY($a_f_X, $a_f_Y) <= 80 Then Return True
        Sleep(20)
    WEnd
    Return True ; Leg time bounded even when blocked.
EndFunc

Func PunchOut_TryUnstuck($a_f_DestX, $a_f_DestY, $a_i_Attempt, $a_f_AggroRange = 0, $a_i_CombatTarget = 0)
    Local $x = Agent_GetAgentInfo(-2, "X"), $y = Agent_GetAgentInfo(-2, "Y")
    Local $dx = $a_f_DestX - $x, $dy = $a_f_DestY - $y
    Local $fLength = Sqrt($dx * $dx + $dy * $dy)
    If $fLength < 80 Then Return False
    $dx /= $fLength
    $dy /= $fLength
    Local $iSide = 1, $fBack = 180, $fSide = 320
    Switch $a_i_Attempt
        Case 2
            $iSide = -1
        Case 3
            $fBack = 280
            $fSide = 520
        Case 4
            $iSide = -1
            $fBack = 280
            $fSide = 520
    EndSwitch
    Local $sSide = "left"
    If $iSide < 0 Then $sSide = "right"
    Out("Stuck recovery " & $a_i_Attempt & "/" & $PUNCH_STUCK_MAX_ATTEMPTS & ": backing up " & $fBack & ", sidestep " & $sSide & " " & $fSide & " toward " & Round($a_f_DestX, 2) & "," & Round($a_f_DestY, 2))
    If Not PunchOut_DetourLeg($x - $dx * $fBack, $y - $dy * $fBack, $a_f_AggroRange, $a_i_CombatTarget) Then Return False
    ; Side step from actual position after backing up, even if back leg was obstructed.
    $x = Agent_GetAgentInfo(-2, "X")
    $y = Agent_GetAgentInfo(-2, "Y")
    Return PunchOut_DetourLeg($x - $dy * $fSide * $iSide, $y + $dx * $fSide * $iSide, $a_f_AggroRange, $a_i_CombatTarget)
EndFunc

Func PunchOut_MoveToWait($a_f_X, $a_f_Y, $a_f_StopDist = 150, $a_i_TimeoutMs = 25000, $a_f_Randomize = 50, $a_f_AggroRange = 0)
    Local $l_i_MapID = Map_GetCharacterInfo("MapID")
    Local $l_i_InstanceType = Map_GetInstanceInfo("Type")
    Local $l_i_Layer = Agent_GetAgentInfo(-2, "Plane")

    Local $l_f_DestX = $a_f_X
    Local $l_f_DestY = $a_f_Y
    If $a_f_Randomize > 0 Then
        $l_f_DestX += Random(-$a_f_Randomize, $a_f_Randomize)
        $l_f_DestY += Random(-$a_f_Randomize, $a_f_Randomize)
    EndIf

    Local $l_t_Timer = TimerInit()
    Local $hMove = 0, $hArrival = 0
    Local $hStuck = TimerInit(), $iStuckAttempts = 0
    Local $fWatchX = Agent_GetAgentInfo(-2, "X"), $fWatchY = Agent_GetAgentInfo(-2, "Y")
    Local $fBestDistance = Agent_GetDistanceToXY($a_f_X, $a_f_Y)
    Local $bMoveExpected = False
    While True
        If Map_GetCharacterInfo("MapID") <> $l_i_MapID Then Return False
        If Map_GetInstanceInfo("Type") <> $l_i_InstanceType Then Return False
        If $l_i_MapID = $MAP_ID_FRONIS Then
            If Not $BotRunning Or PunchOut_EnergyFailsafe() Then Return False
            If PunchOut_IsPunched() Then
                If Not PunchOut_RecoverFromPunch() Then Return False
                $hMove = 0
                $l_t_Timer = TimerInit()
                $hStuck = TimerInit()
                $bMoveExpected = False
            EndIf
        EndIf
        ; In Fronis a death/knockdown flag is a recovery state, not a route failure.
        If $l_i_MapID = $MAP_ID_FRONIS Then
            If PunchOut_IsPunched() Then ContinueLoop
        ElseIf Agent_GetAgentInfo(-2, "IsDead") Then
            Return False
        EndIf
        If $a_f_AggroRange > 0 And $l_i_MapID = $MAP_ID_FRONIS Then
            Local $iFoe = Brawling_GetNextFoe(0, $a_f_AggroRange)
            If $iFoe > 0 Then
                ; Stop the pending route command before handing control to combat.
                Map_MoveLayer(Agent_GetAgentInfo(-2, "X"), Agent_GetAgentInfo(-2, "Y"), Agent_GetAgentInfo(-2, "Plane"))
                Out("Movement interrupted by foe " & $iFoe)
                If Not Brawling_Fight($a_f_AggroRange, $iFoe) Then Return False
                $l_t_Timer = TimerInit()
                $hMove = 0
                $hArrival = 0
                $hStuck = TimerInit()
                $bMoveExpected = False
                ContinueLoop
            EndIf
        EndIf
        Local $bLeashArrival = True
        If $l_i_MapID = $MAP_ID_FRONIS And $g_b_KilroyLeash Then
            Local $iKilroy = PunchOut_GetKilroy()
            $bLeashArrival = False
            If $iKilroy > 0 Then
                $bLeashArrival = Brawling_GetDistance(-2, $iKilroy) <= $PUNCH_KILROY_RANGE And Not Agent_GetAgentInfo($iKilroy, "IsDead") And Agent_GetAgentInfo($iKilroy, "HP") > 0
            EndIf
        EndIf
        If $bLeashArrival And Agent_GetDistanceToXY($a_f_X, $a_f_Y) <= $a_f_StopDist Then
            If $hArrival = 0 Then $hArrival = TimerInit()
            If TimerDiff($hArrival) >= 350 Then Return True
            Sleep(20)
            ContinueLoop
        EndIf
        $hArrival = 0
        If $a_i_TimeoutMs > 0 And TimerDiff($l_t_Timer) > $a_i_TimeoutMs Then
            If $l_i_MapID = $MAP_ID_FRONIS Then
                If PunchOut_IsPunched() Then
                    If Not PunchOut_RecoverFromPunch() Then Return False
                    $l_t_Timer = TimerInit()
                    $hMove = 0
                    ContinueLoop
                EndIf
                If $a_f_AggroRange > 0 And Brawling_GetNextFoe(0, $a_f_AggroRange) > 0 Then
                    $l_t_Timer = TimerInit()
                    ContinueLoop
                EndIf
                Out("Movement timeout: final=" & $g_b_FinalEncounter & " leash=" & $g_b_KilroyLeash & " destination=" & $a_f_X & "," & $a_f_Y & " unstuck attempts=" & $iStuckAttempts)
            EndIf
            Return False
        EndIf
        ; Detect lack of actual displacement, not just lack of waypoint arrival.
        If $l_i_MapID = $MAP_ID_FRONIS Then
            Local $fNowX = Agent_GetAgentInfo(-2, "X"), $fNowY = Agent_GetAgentInfo(-2, "Y")
            Local $fRemaining = Agent_GetDistanceToXY($a_f_X, $a_f_Y)
            If $fRemaining < $fBestDistance - 200 Then
                $fBestDistance = $fRemaining
                $iStuckAttempts = 0
            EndIf
            If Not $bMoveExpected Or Brawling_IsCasting() Or Brawling_ComputeDistance($fWatchX, $fWatchY, $fNowX, $fNowY) >= $PUNCH_STUCK_MIN_MOVE Then
                $fWatchX = $fNowX
                $fWatchY = $fNowY
                $hStuck = TimerInit()
            ElseIf TimerDiff($hStuck) >= $PUNCH_STUCK_MS And $iStuckAttempts < $PUNCH_STUCK_MAX_ATTEMPTS Then
                $iStuckAttempts += 1
                PunchOut_TryUnstuck($l_f_DestX, $l_f_DestY, $iStuckAttempts, $a_f_AggroRange)
                $hMove = 0
                $hStuck = TimerInit()
                $bMoveExpected = False
                ContinueLoop ; KO and combat are rechecked before movement resumes.
            EndIf
        EndIf
        ; Poll for combat frequently; do not continually overwrite attack commands.
        If $hMove = 0 Or TimerDiff($hMove) >= 650 Then
            Local $fMoveX = $l_f_DestX, $fMoveY = $l_f_DestY
            If $l_i_MapID = $MAP_ID_FRONIS And $g_b_KilroyLeash Then
                If Not PunchOut_LeashDestination($fMoveX, $fMoveY) Then
                    Out("Waiting for Kilroy identification; route movement held.")
                    $fMoveX = Agent_GetAgentInfo(-2, "X")
                    $fMoveY = Agent_GetAgentInfo(-2, "Y")
                EndIf
            EndIf
            $bMoveExpected = Agent_GetDistanceToXY($fMoveX, $fMoveY) > 100
            If $l_i_MapID = $MAP_ID_FRONIS Then
                If PunchOut_EnergyFailsafe() Then Return False
                If PunchOut_IsPunched() Then ContinueLoop
            EndIf
            Map_MoveLayer($fMoveX, $fMoveY, Agent_GetAgentInfo(-2, "Plane"))
            $hMove = TimerInit()
        EndIf
        Sleep(20)
    WEnd
EndFunc

Func Update($sText)
    _GUICtrlStatusBar_SetText($StatusBar1, $sText, 0)
    Out($sText)
EndFunc

; Same order as Kilroy: one scroll per run, first match in inventory wins.
Func PunchOut_IsFarmScroll($a_i_ModelID)
    Switch $a_i_ModelID
        Case 21233, 5595, 5611, 5594, 5975, 5976, 5853
            Return True
    EndSwitch
    Return False
EndFunc

Func UseFarmScroll()
    If GUICtrlRead($gUseScrollCheckbox) <> $GUI_CHECKED Then Return False

    Local $aScrolls[7][2] = [ _
            [21233, "Lightbringer Scroll"], _
            [5595, "Berserkers Insight"], _
            [5611, "Slayers Insight"], _
            [5594, "Heros Insight"], _
            [5975, "Rampagers Insight"], _
            [5976, "Hunters Insight"], _
            [5853, "Adventurers Insight"]]

    For $i = 0 To UBound($aScrolls) - 1
        Local $iItemID = Item_FindItemByModelID($aScrolls[$i][0])
        If $iItemID = 0 Then ContinueLoop
        If Item_GetItemInfoByItemID($iItemID, "Bag") = 0 Then ContinueLoop
        Update("Using " & $aScrolls[$i][1])
        Item_UseItem($iItemID)
        Return True
    Next

    Out("No scrolls found")
    Return False
EndFunc

; Survivor title points match Kilroy: rank 0/1/2, stop at rank 3 (1,337,500).
Func Survivor_Status()
    Return GUICtrlRead($gSurvivorCheckbox) = $GUI_CHECKED
EndFunc

Func Survivor_Display()
    If Not Survivor_Status() Then Return

    Local Const $iMaxTitle = 1337500
    Local $iPoints = Title_GetTitleInfo($GC_E_TITLEID_SURVIVOR, "CurrentPoints")
    Local $iRemaining = $iMaxTitle - $iPoints
    If $iRemaining < 0 Then $iRemaining = 0

    Out("Xp pts remaining to max title: " & $iRemaining)

    If $iPoints < 140600 Then
        Out("Survivor title rank 0.")
    ElseIf $iPoints < 587500 Then
        Out("Survivor title rank 1.")
    ElseIf $iPoints < $iMaxTitle Then
        Out("Survivor title rank 2.")
    Else
        Out("Survivor title rank 3.")
        Update("Survivor title maxed. Stopping.")
        $BotRunning = False
        GUICtrlSetData($Start, "Start")
        PunchOut_SetRunControls(True)
    EndIf
EndFunc

Func UpdateGUIStats()
    GUICtrlSetData($RunsLabel, "Runs: " & $g_i_Runs)
    GUICtrlSetData($SuccessLabel, "Success: " & $g_i_Successes)
    GUICtrlSetData($FailuresLabel, "Failures: " & $g_i_Fails)
    GUICtrlSetData($Ales, "Ales: " & $g_i_Ales)

    Local $iDiff = TimerDiff($g_i_StartTime)
    Local $iHours = Floor($iDiff / 3600000)
    Local $iMins = Floor(Mod($iDiff, 3600000) / 60000)
    Local $iSecs = Floor(Mod($iDiff, 60000) / 1000)
    GUICtrlSetData($TimeLabel, StringFormat("Time: %02d:%02d:%02d", $iHours, $iMins, $iSecs))
EndFunc

Func PunchOut_AutoEnterSelectedCharacter($a_s_Character)
    Local $l_h_Wnd = $g_h_GWWindow
    If $l_h_Wnd = 0 Then $l_h_Wnd = Scanner_GetHwnd($g_i_GWProcessId)
    If $l_h_Wnd = 0 Then Return False

    If PreGame_Ptr() = 0 Then Return True

    Local $l_i_CurrentIndex = PreGame_ChosenCharacter()
    Local $l_s_CurrentName = StringStripWS(PreGame_CharName($l_i_CurrentIndex), 3)

    If StringCompare($l_s_CurrentName, $a_s_Character, 0) <> 0 Then
        Local $l_i_InitialIndex = $l_i_CurrentIndex
        Local $l_i_Attempts = 0
        While $l_i_Attempts < 25
            ControlSend($l_h_Wnd, "", "", "{RIGHT}")
            Sleep(250)
            $l_i_CurrentIndex = PreGame_ChosenCharacter()
            $l_s_CurrentName = StringStripWS(PreGame_CharName($l_i_CurrentIndex), 3)
            If StringCompare($l_s_CurrentName, $a_s_Character, 0) = 0 Then ExitLoop
            $l_i_Attempts += 1
            If $l_i_Attempts > 1 And $l_i_CurrentIndex = $l_i_InitialIndex Then ExitLoop
        WEnd

        If StringCompare($l_s_CurrentName, $a_s_Character, 0) <> 0 Then
            Update("Character '" & $a_s_Character & "' not found on this account")
            Return False
        EndIf
    EndIf

    ControlSend($l_h_Wnd, "", "", "{ENTER}")
    While PreGame_Ptr() <> 0
        Sleep(500)
    WEnd
    Map_WaitMapLoading()
    Sleep(1000)
    Return True
EndFunc

; Finds the nearest Gadget (Chest/Signpost) to specific coords
Func GetNearestSignpostToCoords($a_f_X, $a_f_Y)
    Local $l_i_MaxAgents = Agent_GetMaxAgents()
    Local $l_i_BestID = 0
    Local $l_f_MinDist = 500 ; Max range to search

    For $i = 1 To $l_i_MaxAgents
        Local $l_p_Agent = Agent_GetAgentPtr($i)
        If $l_p_Agent = 0 Then ContinueLoop

        ; Filter for Gadgets (0x200) only
        Local $l_i_Type = Agent_GetAgentInfo($i, "Type")
        If $l_i_Type <> 0x200 Then ContinueLoop

        Local $l_f_AgentX = Agent_GetAgentInfo($i, "X")
        Local $l_f_AgentY = Agent_GetAgentInfo($i, "Y")

        Local $l_f_Dist = Sqrt(($a_f_X - $l_f_AgentX)^2 + ($a_f_Y - $l_f_AgentY)^2)

        If $l_f_Dist < $l_f_MinDist Then
            $l_f_MinDist = $l_f_Dist
            $l_i_BestID = $i
        EndIf
    Next

    Return $l_i_BestID
EndFunc


Func PunchOut_FindAgentByPlayerNumber($a_i_PlayerNumber)
    Local $l_i_MaxAgents = Agent_GetMaxAgents()
    For $i = 1 To $l_i_MaxAgents
        If Agent_GetAgentPtr($i) = 0 Then ContinueLoop
        If Agent_GetAgentInfo($i, "PlayerNumber") = $a_i_PlayerNumber Then Return $i
    Next
    Return 0
EndFunc

; Finds the nearest Friendly NPC (Allegiance 0x6)
Func GetNearestNPC($a_f_X, $a_f_Y)
    Local $l_i_MaxAgents = Agent_GetMaxAgents()
    Local $l_i_BestID = 0
    Local $l_f_MinDist = 500

    For $i = 1 To $l_i_MaxAgents - 1
        Local $l_p_Agent = Agent_GetAgentPtr($i)
        If $l_p_Agent = 0 Then ContinueLoop
        If Agent_GetAgentInfo($l_p_Agent, "Type") <> $GC_I_AGENT_TYPE_LIVING Then ContinueLoop

        Local $l_i_Allegiance = Agent_GetAgentInfo($i, "Allegiance")
        If $l_i_Allegiance <> 0x6 Then ContinueLoop

        Local $l_f_AgentX = Agent_GetAgentInfo($i, "X")
        Local $l_f_AgentY = Agent_GetAgentInfo($i, "Y")

        Local $l_f_Dist = Sqrt(($a_f_X - $l_f_AgentX)^2 + ($a_f_Y - $l_f_AgentY)^2)

        If $l_f_Dist < $l_f_MinDist Then
            $l_f_MinDist = $l_f_Dist
            $l_i_BestID = $i
        EndIf
    Next

    Return $l_i_BestID
EndFunc
#EndRegion Helper Functions
