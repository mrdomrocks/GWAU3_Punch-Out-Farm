#cs
;;; Punch Out Farmer = Created by MrDomRocks
; Hard Mode and Normal Mode
: Punch and Run
#ce
#include-once

; === Constants ===
Global Const $RARITY_Gold = 2624
Global Const $RARITY_Purple = 2626
Global Const $RARITY_Blue = 2623
Global Const $RARITY_White = 2621
Global Const $ITEM_ID_Lockpicks = 22751
Global Const $ITEM_ID_Dyes = 146
Global Const $PUNCH_PRIORITY_TOLERANCE = 250 ; distance beyond nearest eligible foe
Global Const $PUNCH_UNTRACKED_DEFENSE_RANGE = 350 ; no blind pursuit if Kilroy is missing
Global Const $PUNCH_LOCAL_PREEMPT_RANGE = 1000 ; final-group preemption must be local
Global Const $PUNCH_RECOVERY_HANDOFF_MS = 1500 ; stable standing with restored combat bar
Global Const $ITEM_ExtraID_BlackDye = 10
Global Const $ITEM_ExtraID_WhiteDye = 12

; === Global Variables ===
Global $g_h_EditText
Global $g_s_LastLogMessage = ""

#Region Other
Func GetIsDead($aAgent = -2)
    Return Agent_GetAgentInfo($aAgent, "IsDead")
EndFunc   ;==>GetIsDead

Func GetPartyDead()
    ; Simplified to just check player since heroes are kicked
    Return GetIsDead(-2)
EndFunc   ;==>GetPartyDead
#EndRegion Other

#Region Gui
;~ Description: Print to console with timestamp
Func Out($TEXT)
    If $TEXT = $g_s_LastLogMessage Then Return
    $g_s_LastLogMessage = $TEXT

    Local $TEXTLEN = StringLen($TEXT)
    Local $CONSOLELEN = _GUICtrlEdit_GetTextLen($g_h_EditText)
    If $TEXTLEN + $CONSOLELEN > 30000 Then GUICtrlSetData($g_h_EditText, StringRight(_GUICtrlEdit_GetText($g_h_EditText), 30000 - $TEXTLEN - 1000))
    _GUICtrlRichEdit_SetCharColor($g_h_EditText, $COLOR_BLACK)
    _GUICtrlEdit_AppendText($g_h_EditText, @CRLF & $TEXT)
    _GUICtrlEdit_Scroll($g_h_EditText, 1)
EndFunc

#EndRegion Gui

#Region Combat
Func Brawling_ComputeDistance($x1, $y1, $x2, $y2)
    Return Sqrt(($x2 - $x1) ^ 2 + ($y2 - $y1) ^ 2)
EndFunc

Func Brawling_GetDistance($aAgent1, $aAgent2)
    Return Brawling_ComputeDistance(Agent_GetAgentInfo($aAgent1, 'X'), Agent_GetAgentInfo($aAgent1, 'Y'), Agent_GetAgentInfo($aAgent2, 'X'), Agent_GetAgentInfo($aAgent2, 'Y'))
EndFunc

Func Brawling_IsRecharged($aSkill)
    If Not Skill_GetSkillbarInfo($aSkill, "HasSkill") Then Return False
    Return Skill_GetSkillbarInfo($aSkill, "RechargeTime") = 0
EndFunc

; Recharge plus the bar's adrenaline costs. Slots 4/5/6 need 100/250/175.
Func Brawling_SkillReady($aSlot)
    If Not Brawling_IsRecharged($aSlot) Then Return False
    If $aSlot < 1 Or $aSlot > 7 Then Return True
    Local $iNeed = $intAdrenaline[$aSlot - 1]
    If $iNeed > 0 And Skill_GetSkillbarInfo($aSlot, "AdrenalineB") < $iNeed Then Return False
    Return True
EndFunc

Func Brawling_IsCasting()
    Return Agent_GetAgentInfo(-2, "IsCasting")
EndFunc

Func Brawling_UseSkillEx($aSkill, $aTgt)
    If PunchOut_EnergyFailsafe() Or PunchOut_IsPunched() Then Return False
    If Brawling_IsCasting() Or Not Brawling_SkillReady($aSkill) Then Return False
    Local $iBefore = Skill_GetSkillbarInfo($aSkill, "AdrenalineB")
    Local $bCasting = False
    Local $hStart = TimerInit()
    Skill_UseSkill($aSkill, $aTgt)
    Do
        Sleep(40)
        If Not $BotRunning Or Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
        If PunchOut_EnergyFailsafe() Or PunchOut_IsPunched() Then Return False
        If Skill_GetSkillbarInfo($aSkill, "RechargeTime") > 0 Then Return True
        If $intAdrenaline[$aSkill - 1] > 0 And Skill_GetSkillbarInfo($aSkill, "AdrenalineB") < $iBefore Then Return True
        If Brawling_IsCasting() Then
            $bCasting = True
        ElseIf $bCasting Then
            Return True
        EndIf
        If Agent_GetAgentInfo($aTgt, "HP") <= 0 Then Return False
    Until TimerDiff($hStart) >= 1600
    Return False
EndFunc

Func Brawling_EnemyFilter($aAgentPtr)
    If Agent_GetAgentInfo($aAgentPtr, 'Allegiance') <> 3 Then Return False
    If Agent_GetAgentInfo($aAgentPtr, 'HP') <= 0 Then Return False
    If Agent_GetAgentInfo($aAgentPtr, 'IsDead') > 0 Then Return False
    Return True
EndFunc

Func GetNumberOfFoesInRangeOfAgent($aAgentID = -2, $aRange = 1200, $aType = $GC_I_AGENT_TYPE_LIVING, $aReturnMode = 0, $aCustomFilter = "Brawling_EnemyFilter")
    Return GetAgents($aAgentID, $aRange, $aType, $aReturnMode, $aCustomFilter)
EndFunc

; Check a live hostile agent ID before selecting or continuing an attack.
Func Brawling_IsValidFoe($a_i_AgentID, $a_f_Range)
    If $a_i_AgentID <= 0 Then Return False
    Local $pAgent = Agent_GetAgentPtr($a_i_AgentID)
    If $pAgent = 0 Then Return False
    If Agent_GetAgentInfo($a_i_AgentID, "Type") <> $GC_I_AGENT_TYPE_LIVING Then Return False
    ; Use the agent ID consistently, as the movement and combat API does.
    If Not Brawling_EnemyFilter($a_i_AgentID) Then Return False
    If $a_f_Range <= 0 Then Return True ; Keep an already engaged foe until it dies.
    Return Brawling_GetDistance($a_i_AgentID, -2) <= $a_f_Range
EndFunc

; Model priority is explicit; PlayerNumber is the NPC model ID in this API.
; Ordinary hostile foes are cleared before the final boss / Ettin / boss group.
; Final-group targets can be preempted by higher-priority local living foes.
Func Brawling_GetModelPriority($a_i_ModelID)
    Switch $a_i_ModelID
        Case 5895
            Return 1
        Case 6743
            Return 2
        Case 6744
            Return 3
        Case 6746
            Return 4
        Case 6745 ; First boss of final group
            Return 6
        Case 2650 ; Ettin
            Return 7
        Case 6741 ; Final boss
            Return 8
    EndSwitch
    Return 5 ; All other hostile foes before the final three models.
EndFunc

; Safe 1-based wrap helper to avoid Mod() compatibility issues on some setups.
Func PunchOut_WrapIndex($a_i_Start, $a_i_Offset, $a_i_Max)
    If $a_i_Max < 1 Then Return 0
    Local $iValue = $a_i_Start + $a_i_Offset
    While $iValue > $a_i_Max
        $iValue -= $a_i_Max
    WEnd
    While $iValue < 1
        $iValue += $a_i_Max
    WEnd
    Return $iValue
EndFunc

; Scan the full route range, but rank only the closest local group.
; This prevents a distant priority-1 foe from pulling us through several packs.
; When the final encounter is active and only final-group foes are eligible,
; retain the explicit boss/Ettin/boss order.
Func Brawling_GetNextFoe($a_i_PreviousID = 0, $a_f_Range = 1500)
    Local $iMax = Agent_GetMaxAgents()
    If $iMax < 1 Or $a_f_Range <= 0 Then Return 0
    If $a_i_PreviousID < 0 Or $a_i_PreviousID > $iMax Then $a_i_PreviousID = 0
    Static $hBossCheck = 0
    If $g_b_KilroyLeash And Not $g_b_FinalEncounter And ($hBossCheck = 0 Or TimerDiff($hBossCheck) >= 500) Then
        $hBossCheck = TimerInit()
        Local $iFirstBoss = PunchOut_FindAgentByPlayerNumber(6745)
        If $iFirstBoss > 0 Then
            If Agent_GetAgentInfo($iFirstBoss, "IsDead") Or Agent_GetAgentInfo($iFirstBoss, "HP") <= 0 Then PunchOut_BeginFinalEncounter("first boss 6745 already defeated")
        EndIf
    EndIf

    Local $iKilroy = PunchOut_GetKilroy()
    Local $aCandidates[$iMax][3], $iCount = 0
    Local $fNearest = $a_f_Range + 1, $bOrdinaryFound = False
    For $iOffset = 1 To $iMax
        Local $iID = PunchOut_WrapIndex($a_i_PreviousID, $iOffset, $iMax)
        If Not Brawling_IsValidFoe($iID, $a_f_Range) Then ContinueLoop
        Local $fDistance = Brawling_GetDistance($iID, -2)
        If Not PunchOut_WithinKilroy($iID, $iKilroy) Then ContinueLoop
        ; If Kilroy cannot be resolved, defend locally but do not chase blind.
        If $g_b_KilroyLeash And $iKilroy = 0 And $fDistance > $PUNCH_UNTRACKED_DEFENSE_RANGE Then ContinueLoop
        Local $iRank = Brawling_GetModelPriority(Agent_GetAgentInfo($iID, "PlayerNumber"))
        $aCandidates[$iCount][0] = $iID
        $aCandidates[$iCount][1] = $fDistance
        $aCandidates[$iCount][2] = $iRank
        $iCount += 1
        If $fDistance < $fNearest Then $fNearest = $fDistance
        If $iRank < 6 Then $bOrdinaryFound = True
    Next
    If $iCount = 0 Then Return 0

    Local $iBestID = 0, $iBestRank = 999, $fBestDistance = $a_f_Range + 1
    Local $bFinalOnly = $g_b_FinalEncounter And Not $bOrdinaryFound
    For $i = 0 To $iCount - 1
        Local $fCandidateDistance = $aCandidates[$i][1]
        Local $iCandidateRank = $aCandidates[$i][2]
        If Not $bFinalOnly And $fCandidateDistance > $fNearest + $PUNCH_PRIORITY_TOLERANCE Then ContinueLoop
        If $iCandidateRank > $iBestRank Then ContinueLoop
        If $iCandidateRank = $iBestRank And $fCandidateDistance >= $fBestDistance Then ContinueLoop
        $iBestID = $aCandidates[$i][0]
        $iBestRank = $iCandidateRank
        $fBestDistance = $fCandidateDistance
    Next
    Return $iBestID
EndFunc

; Keep ordinary foe target locks, but interrupt the final group if an earlier
; priority foe appears. This includes unlisted ordinary hostiles (rank 5).
Func Brawling_GetPriorityUpgrade($a_i_Target, $a_f_Range)
    If Not Brawling_IsValidFoe($a_i_Target, 0) Then Return 0
    Local $iRank = Brawling_GetModelPriority(Agent_GetAgentInfo($a_i_Target, "PlayerNumber"))
    If $iRank < 6 Then Return 0
    Local $iCandidate = Brawling_GetNextFoe($a_i_Target, $a_f_Range)
    If $iCandidate = 0 Or $iCandidate = $a_i_Target Then Return 0
    Local $iCandidateRank = Brawling_GetModelPriority(Agent_GetAgentInfo($iCandidate, "PlayerNumber"))
    If $iCandidateRank >= $iRank Then Return 0
    If Not ($g_b_FinalEncounter And $iCandidateRank >= 6) Then
        Local $fCandidateDistance = Brawling_GetDistance($iCandidate, -2)
        If $fCandidateDistance > $PUNCH_LOCAL_PREEMPT_RANGE Then Return 0
        If $fCandidateDistance > Brawling_GetDistance($a_i_Target, -2) + $PUNCH_PRIORITY_TOLERANCE Then Return 0
    EndIf
    Return $iCandidate
EndFunc

; Brawling KO can be reported by the dead/knockdown flags before CurrentHP updates.
Func PunchOut_IsZeroHealth()
    If Agent_GetAgentInfo(-2, "IsDead") Then Return True
    If Agent_GetAgentInfo(-2, "HP") <= 0 Then Return True
    Return Agent_GetAgentInfo(-2, "CurrentHP") <= 1
EndFunc

Func PunchOut_IsPunched()
    If PunchOut_IsZeroHealth() Then Return True
    Return Agent_GetAgentInfo(-2, "IsKnockedDown") <> 0
EndFunc

Func PunchOut_EnergyFailsafe()
    If $g_b_PunchAbortRun Then Return True
    If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
    If Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then Return False
    ; Do NOT gate the cutoff on HP, IsDead or IsKnockedDown. Those fields can lag.
    Local $iCap = Agent_GetAgentInfo(-2, "MaxEnergy")
    If $iCap < $PUNCH_KO_MAX_ENERGY Then Return False
    Local $sReason = "maximum energy reached cutoff " & $PUNCH_KO_MAX_ENERGY
    Local $iEnergy = Agent_GetAgentInfo(-2, "CurrentEnergy")

    ; Latch before sending travel. No GUI calls, resign, sleep, or recovery skill first.
    $g_b_PunchAbortRun = True
    $g_i_Fails += 1
    Local $vSend = PunchOut_SendTravel($MAP_ID_SURVIVOR_ESCAPE)
    Local $iSendError = @error, $iSendExtended = @extended
    Out("Survivor escape: " & $sReason & " energy=" & Round($iEnergy, 2) & "/" & $iCap & ". Travel requested to Boreal Station (675). send=" & String($vSend) & " error=" & $iSendError & " extended=" & $iSendExtended)
    UpdateGUIStats()
    ; Keep the bot running, but keep the aborted run latched until it unwinds.
    ; Arrival verification is AFTER the travel request, never before it.
    Local $hArrival = TimerInit()
    While $BotRunning And TimerDiff($hArrival) < $PUNCH_TRAVEL_TIMEOUT_MS
        If Map_GetCharacterInfo("MapID") = $MAP_ID_SURVIVOR_ESCAPE And Map_GetInstanceInfo("IsOutpost") And Agent_GetAgentPtr(-2) <> 0 Then ExitLoop
        Sleep(50)
    WEnd
    If Not $BotRunning Then
        Update("Survivor escape: manually paused; automatic restart cancelled.")
    ElseIf Map_GetCharacterInfo("MapID") = $MAP_ID_SURVIVOR_ESCAPE And Map_GetInstanceInfo("IsOutpost") And Agent_GetAgentPtr(-2) <> 0 Then
        ; Return True to abort every old route caller. MainBotLoop will travel to
        ; Gunnar's Hold; RunPunchOutSequence clears the latch for the next run.
        Update("Survivor escape: Boreal Station reached. Restarting automatically via Gunnar's Hold.")
    Else
        If $BotRunning Then ToggleBot()
        Update("Survivor escape: travel requested, arrival not confirmed. Paused; check the game immediately.")
    EndIf
    Return True
EndFunc

; Replace long in-instance waits with short polls so recovery/escape wins over route work.
Func PunchOut_SafetyWait($a_i_MS, $a_i_Target = 0)
    Local $hWait = TimerInit()
    Do
        If Not $BotRunning Or $g_b_PunchAbortRun Then Return False
        If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Or Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then Return False
        If PunchOut_EnergyFailsafe() Then Return False
        If PunchOut_IsPunched() Then
            If Not PunchOut_RecoverFromPunch($a_i_Target) Then Return False
        EndIf
        If TimerDiff($hWait) >= $a_i_MS Then Return True
        Sleep(20)
    Until False
EndFunc

; Resolve the equipped recovery skill by ID, not by a fixed bar slot.
; GwAu3 Skill_GetSkillbarInfo exposes the SkillID field for slots 1..8.
Func PunchOut_GetRecoverySlot()
    For $iSlot = 1 To 8
        If PunchOut_IsRecoverySlot($iSlot) Then Return $iSlot
    Next
    Return 0
EndFunc

Func PunchOut_IsRecoverySlot($a_i_Slot)
    Return Skill_GetSkillbarInfo($a_i_Slot, "SkillID") = $PUNCH_KO_SKILL_ID
EndFunc

; Release the final encounter leash as soon as the first boss is confirmed dead,
; including during KO. Do not wait for the outer combat loop to count the kill.
Func PunchOut_CheckRecoveryBoss($a_i_Target, $a_b_Scan = False)
    If $g_b_FinalEncounter Or Not $g_b_KilroyLeash Then Return
    Local $iBoss = 0
    If $a_i_Target > 0 And Agent_GetAgentPtr($a_i_Target) <> 0 Then
        If Agent_GetAgentInfo($a_i_Target, "PlayerNumber") = 6745 Then $iBoss = $a_i_Target
    EndIf
    If $iBoss = 0 And $a_b_Scan Then $iBoss = PunchOut_FindAgentByPlayerNumber(6745)
    If $iBoss <= 0 Then Return
    If Agent_GetAgentPtr($iBoss) = 0 Then Return
    If Agent_GetAgentInfo($iBoss, "IsDead") Or Agent_GetAgentInfo($iBoss, "HP") <= 0 Then PunchOut_BeginFinalEncounter("first boss 6745 defeated during recovery")
EndFunc

; A restored offensive skill bar allows the main combat loop to take over even
; if all skills are recharging or a recovery attack probe is not confirmed.
Func PunchOut_HasOffensiveBar($a_i_LastSlot)
    For $iSlot = 2 To $a_i_LastSlot
        If Not Skill_GetSkillbarInfo($iSlot, "HasSkill") Then ContinueLoop
        If Skill_GetSkillbarInfo($iSlot, "SkillID") <= 0 Then ContinueLoop
        If PunchOut_IsRecoverySlot($iSlot) Then ContinueLoop
        Return True
    Next
    Return False
EndFunc

; Recovery is latched through KO and brief standing flickers. Prefer an attack
; confirmation, but hand off to normal combat after sustained standing with a
; restored offensive bar instead of trapping the bot in the recovery loop.
Func PunchOut_RecoverFromPunch($a_i_Target = 0)
    If PunchOut_EnergyFailsafe() Then Return False
    Local $hKOStarted = 0, $hLog = TimerInit(), $hPulse = 0
    Local $iLastEnergy = -1, $iLastHP = -1, $iAttempts = 0, $iAPIAttempts = 0, $iAPIRejected = 0, $iMissingSkill = 0
    Local $iRecoveryCap = 0, $iRecoverySlot = 0
    Local $hStanding = 0, $hNoFoe = 0, $hScan = 0, $hPriority = 0, $hEnergyProgress = TimerInit()
    Local $iTarget = $a_i_Target, $iEngaged = 0, $hAttack = 0
    Local $bStandingScanDone = False, $hBarRestored = 0
    Local $iNextSlot = 2, $iProbe = 0, $iProbeAdrenaline = 0, $hProbe = 0
    Local $iLastSlot = Party_GetPartyContextInfo("IsHardMode") ? 7 : 6
    If PunchOut_EnergyFailsafe() Then Return False
    Out("Recovery latched: STAND UP! skill ID " & $PUNCH_KO_SKILL_ID & "; emergency cutoff " & $PUNCH_KO_MAX_ENERGY & ".")
    While $BotRunning
        If $g_b_PunchAbortRun Then Return False
        Local $iMap = Map_GetCharacterInfo("MapID")
        Local $iInstance = Map_GetInstanceInfo("Type")
        If $iMap <> $MAP_ID_FRONIS Or $iInstance = $GC_I_MAP_TYPE_LOADING Then
            ; Record the actual exit, not a misleading waypoint failure. Never travel here.
            $g_b_PunchAbortRun = True
            $g_i_Fails += 1
            If $BotRunning Then ToggleBot()
            UpdateGUIStats()
            Update("Recovery interrupted by map change/loading: map=" & $iMap & " instance=" & $iInstance & " last HP=" & $iLastHP & " last energy=" & $iLastEnergy & "/" & $iRecoveryCap & ". Paused; no travel command sent.")
            Return False
        EndIf

        Local $iHP = Agent_GetAgentInfo(-2, "CurrentHP")
        Local $fHP = Agent_GetAgentInfo(-2, "HP")
        Local $iEnergy = Agent_GetAgentInfo(-2, "CurrentEnergy")
        Local $iMaxEnergy = Agent_GetAgentInfo(-2, "MaxEnergy")
        Local $bZero = PunchOut_IsZeroHealth()
        Local $bDown = $bZero Or Agent_GetAgentInfo(-2, "IsKnockedDown")

        ; Start timing on the first DOWN flag, even when the API reports full HP.
        ; Only clear the episode after a stable standing interval, not a single flicker.
        If $bDown Then
            $hStanding = 0
            If $hKOStarted = 0 Then
                $iRecoveryCap = $iMaxEnergy
                $hKOStarted = TimerInit()
                $hEnergyProgress = TimerInit()
                $iLastEnergy = $iEnergy
                $hPulse = 0
            ElseIf $iEnergy > $iLastEnergy + 0.1 Then
                $hEnergyProgress = TimerInit()
            EndIf
            If $iMaxEnergy > $iRecoveryCap Then $iRecoveryCap = $iMaxEnergy
        Else
            If $hStanding = 0 Then $hStanding = TimerInit()
            If TimerDiff($hStanding) >= $PUNCH_KO_STANDING_MS Then
                $hKOStarted = 0
            EndIf
        EndIf
        $iLastEnergy = $iEnergy
        $iLastHP = $iHP

        ; The maximum-energy cutoff is the ONLY emergency travel trigger.
        ; Slow or stalled STAND UP! recovery must not cause travel below that cap.
        If PunchOut_EnergyFailsafe() Then Return False

        ; Check the original target even if it died during the knockdown.
        ; Leave kill accounting to Brawling_Fight to avoid double counting.
        PunchOut_CheckRecoveryBoss($a_i_Target)
        PunchOut_CheckRecoveryBoss($iTarget)

        ; A brief standing flag is not enough to interrupt recovery.
        Local $bRecovering = $bDown Or $hStanding = 0
        If Not $bRecovering Then $bRecovering = TimerDiff($hStanding) < $PUNCH_KO_STANDING_MS

        ; Any new knockdown cancels the pending combat probe immediately.
        If $bRecovering Then
            $iProbe = 0
            $iEngaged = 0
            $hNoFoe = 0
            $hScan = 0
            $hPriority = 0
            $bStandingScanDone = False
            $hBarRestored = 0
        Else
            ; Force a boss check on the first stable standing scan, rather than
            ; relying on the normal selector's throttled corpse check.
            If Not $bStandingScanDone Then
                PunchOut_CheckRecoveryBoss($a_i_Target, True)
                $bStandingScanDone = True
                $hScan = 0
                Out("Recovery: stable standing; refreshing combat targets.")
            EndIf
            ; Before probing an attack, prefer ordinary foes over final-group targets.
            ; No scanning during KO, and no retarget during an outstanding probe.
            If $iProbe = 0 And ($hPriority = 0 Or TimerDiff($hPriority) >= 250) Then
                $hPriority = TimerInit()
                Local $iUpgrade = Brawling_GetPriorityUpgrade($iTarget, $PUNCH_COMBAT_RANGE)
                If $iUpgrade > 0 Then
                    Out("Recovery priority switch: " & Agent_GetAgentInfo($iTarget, "PlayerNumber") & " -> " & Agent_GetAgentInfo($iUpgrade, "PlayerNumber"))
                    $iTarget = $iUpgrade
                    $iEngaged = 0
                    $iNextSlot = 2
                EndIf
            EndIf
            ; Keep a living ordinary foe locked only while its pursuit is legal.
            ; Reacquire with the same local selector used by normal combat.
            Local $bTargetEligible = Brawling_IsValidFoe($iTarget, 0)
            If $bTargetEligible And $g_b_KilroyLeash Then
                Local $iRecoveryKilroy = PunchOut_GetKilroy()
                If $iRecoveryKilroy > 0 Then
                    $bTargetEligible = PunchOut_WithinKilroy($iTarget, $iRecoveryKilroy) And Brawling_GetDistance(-2, $iRecoveryKilroy) <= $PUNCH_KILROY_RANGE
                Else
                    $bTargetEligible = Brawling_GetDistance($iTarget, -2) <= $PUNCH_UNTRACKED_DEFENSE_RANGE
                EndIf
            EndIf
            If Not $bTargetEligible Then
                $iTarget = 0
                $iProbe = 0
                $iEngaged = 0
                If $hScan = 0 Or TimerDiff($hScan) >= 250 Then
                    $iTarget = Brawling_GetNextFoe(0, $PUNCH_COMBAT_RANGE)
                    If $g_b_KilroyLeash And $iTarget > 0 Then
                        Local $iScanKilroy = PunchOut_GetKilroy()
                        If $iScanKilroy > 0 And Brawling_GetDistance(-2, $iScanKilroy) > $PUNCH_KILROY_RANGE Then $iTarget = 0
                    EndIf
                    $hScan = TimerInit()
                EndIf
            EndIf

            If Brawling_IsValidFoe($iTarget, 0) Then
                $hNoFoe = 0
                ; Read back the attack's state rather than trusting HP or a send result.
                If $iProbe > 0 Then
                    If Skill_GetSkillbarInfo($iProbe, "RechargeTime") > 0 Or _
                        ($intAdrenaline[$iProbe - 1] > 0 And Skill_GetSkillbarInfo($iProbe, "AdrenalineB") < $iProbeAdrenaline) Then
                        Update("Recovery complete: attack skill " & $iProbe & " confirmed on foe " & $iTarget & " HP=" & $iHP & " energy=" & $iEnergy & "/" & $iMaxEnergy)
                        Return True
                    EndIf
                    ; Resume recovery promptly when an attack fails to start. Only a visibly
                    ; casting attack gets a longer confirmation window.
                    If TimerDiff($hProbe) >= 150 And Not Brawling_IsCasting() Then $iProbe = 0
                    If TimerDiff($hProbe) >= 600 Then $iProbe = 0
                EndIf
            Else
                ; No foe means an attack cannot be confirmed. Only release when standing
                ; with positive HP for a sustained interval, with repeated empty scans.
                If $iHP > 1 And $fHP > 0 Then
                    If $hNoFoe = 0 Then $hNoFoe = TimerInit()
                    If TimerDiff($hNoFoe) >= 350 Then
                        Update("Recovery complete: standing, no living foe in combat range. HP=" & $iHP)
                        Return True
                    EndIf
                Else
                    $hNoFoe = 0
                EndIf
            EndIf
        EndIf

        ; A basic attack or an unavailable skill may never produce a successful
        ; probe. Once the player is truly standing and the combat bar is back,
        ; let Brawling_Fight handle attacks, skill rotation and stuck recovery.
        If Not $bRecovering And $iHP > 1 And $fHP > 0 And PunchOut_HasOffensiveBar($iLastSlot) Then
            If $hBarRestored = 0 Then $hBarRestored = TimerInit()
            If TimerDiff($hBarRestored) >= $PUNCH_RECOVERY_HANDOFF_MS Then
                If PunchOut_EnergyFailsafe() Then Return False
                If Not PunchOut_IsPunched() Then
                    Update("Recovery complete: standing with restored combat bar; handing off to normal combat. foe=" & $iTarget & " HP=" & $iHP)
                    Return True
                EndIf
            EndIf
        Else
            $hBarRestored = 0
        EndIf

        ; Repeated short bursts: no long inter-burst wait and no HP/energy gate.
        ; Check the escape cutoff before and after each press, including during a burst.
        If $bRecovering Then
            For $iBurst = 1 To $PUNCH_KO_BURST_COUNT
                If Not $BotRunning Or $g_b_PunchAbortRun Then Return False
                If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Or Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then ExitLoop
                If PunchOut_EnergyFailsafe() Then Return False
                ; Sample standing across individual presses, not just once per burst.
                If PunchOut_IsPunched() Then
                    $hStanding = 0
                Else
                    If $hStanding = 0 Then $hStanding = TimerInit()
                    If TimerDiff($hStanding) >= $PUNCH_KO_STANDING_MS Then ExitLoop
                EndIf
                ; Keep polling while waiting for the next API request.
                While $hPulse <> 0 And TimerDiff($hPulse) < $PUNCH_KO_PULSE_MS
                    If Not $BotRunning Or $g_b_PunchAbortRun Then Return False
                    If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Or Map_GetInstanceInfo("Type") = $GC_I_MAP_TYPE_LOADING Then ExitLoop 2
                    If PunchOut_EnergyFailsafe() Then Return False
                    Sleep(5)
                WEnd
                If PunchOut_EnergyFailsafe() Then Return False
                $hPulse = TimerInit()
                ; Validate the cached slot, or resolve it again if the bar changed.
                If $iRecoverySlot > 0 Then
                    If Not PunchOut_IsRecoverySlot($iRecoverySlot) Then $iRecoverySlot = 0
                EndIf
                If $iRecoverySlot = 0 Then $iRecoverySlot = PunchOut_GetRecoverySlot()
                If PunchOut_EnergyFailsafe() Then Return False
                If $iRecoverySlot > 0 Then
                    ; GwAu3 rejects target 0. -2 resolves to the player's own agent.
                    ; True means the API accepted the request, not confirmed game activation.
                    If Skill_UseSkill($iRecoverySlot, -2) Then
                        $iAPIAttempts += 1
                    Else
                        $iAPIRejected += 1
                    EndIf
                Else
                    $iMissingSkill += 1
                EndIf
                $iAttempts += 1
                If PunchOut_EnergyFailsafe() Then Return False
            Next
            ; Re-read current state on the next loop, never attack using pre-burst flags.
        EndIf

        If PunchOut_EnergyFailsafe() Then Return False
        ; Probe a ready offensive slot immediately after standing. 500 HP remains a
        ; recovery goal, not a hard barrier to defending against a live attacker.
        If Not $bRecovering And $iHP > 1 And $fHP > 0 And $iProbe = 0 And Brawling_IsValidFoe($iTarget, 0) Then
            If Not Brawling_IsCasting() Then
                If $iEngaged <> $iTarget Or $hAttack = 0 Or TimerDiff($hAttack) >= 1500 Then
                    Agent_ChangeTarget($iTarget)
                    Agent_Attack($iTarget)
                    $iEngaged = $iTarget
                    $hAttack = TimerInit()
                EndIf
                For $iOffset = 0 To $iLastSlot - 2
                    ; Wrap within slots 2..6/7, never duplicate slot 2 or skip a slot.
                    Local $iSlot = 1 + PunchOut_WrapIndex($iNextSlot - 1, $iOffset, $iLastSlot - 1)
                    If PunchOut_IsRecoverySlot($iSlot) Then ContinueLoop
                    If Not Brawling_SkillReady($iSlot) Then ContinueLoop
                    $iProbeAdrenaline = Skill_GetSkillbarInfo($iSlot, "AdrenalineB")
                    $iProbe = $iSlot
                    $iNextSlot = 1 + PunchOut_WrapIndex($iSlot, 0, $iLastSlot - 1)
                    $hProbe = TimerInit()
                    Skill_UseSkill($iSlot, $iTarget)
                    ExitLoop
                Next
            EndIf
        EndIf

        If TimerDiff($hLog) >= 1000 Then
            Out("Recovery: HP=" & $iHP & " energy=" & $iEnergy & "/" & $iMaxEnergy & " KO cap=" & $iRecoveryCap & " escape cap=" & $PUNCH_KO_MAX_ENERGY & " down=" & $bDown & " foe=" & $iTarget & " probe=" & $iProbe & " skill ID=" & $PUNCH_KO_SKILL_ID & " slot=" & $iRecoverySlot & " burst passes=" & $iAttempts & " API accepted=" & $iAPIAttempts & " API rejected=" & $iAPIRejected & " missing skill=" & $iMissingSkill)
            $hLog = TimerInit()
        EndIf

        Sleep(5)
    WEnd
    Return False
EndFunc

Func Brawling_Fight($x, $a_i_FirstTarget = 0)
    If $g_b_PunchAbortRun Or Not $BotRunning Then Return False
    Local $iNextSlot = 1
    Local $target = $a_i_FirstTarget, $iPreviousTarget = 0, $hFight = TimerInit(), $hAttack = TimerInit()
    Local $bEngaged = False, $hDiagnostic = TimerInit(), $hPriorityScan = 0
    Local $iProgressTarget = 0, $fLastFoeHP = 2
    Local $iStuckTarget = 0, $iCombatStuckAttempts = 0, $hCombatStuck = TimerInit()
    Local $fCombatWatchX = Agent_GetAgentInfo(-2, "X"), $fCombatWatchY = Agent_GetAgentInfo(-2, "Y")
    Local $fBestCombatDistance = 0
    While $BotRunning
        If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
        If PunchOut_EnergyFailsafe() Then Return False
        Sleep(20)
        If PunchOut_EnergyFailsafe() Then Return False
        If PunchOut_IsPunched() Then
            If Not PunchOut_RecoverFromPunch($target) Then Return False
            ; Recheck final-group priorities immediately after recovering. Keep
            ; the previous ID for confirmed-kill accounting, then select anew.
            PunchOut_CheckRecoveryBoss($target, True)
            $bEngaged = False
            $hPriorityScan = 0
            $hFight = TimerInit()
            $hCombatStuck = TimerInit()
            ContinueLoop
        EndIf
        If Not Brawling_IsValidFoe($target, 0) Then
            If $target > 0 Then
                ; Do not interpret a vanished/invalid live target as a cleared fight.
                If Agent_GetAgentPtr($target) = 0 Then
                    If Not PunchOut_SafetyWait(300, $target) Then Return False
                    If Agent_GetAgentPtr($target) = 0 Then
                        Out("Target disappeared before death could be confirmed: " & $target & "; rescanning without counting a kill.")
                        $iPreviousTarget = $target
                        $target = 0
                        $bEngaged = False
                        $hFight = TimerInit()
                        ContinueLoop
                    EndIf
                    ContinueLoop
                EndIf
                If Agent_GetAgentInfo($target, "IsDead") Or Agent_GetAgentInfo($target, "HP") <= 0 Then
                    $g_i_PunchConfirmedKills += 1
                    If Agent_GetAgentInfo($target, "PlayerNumber") = 6745 Then PunchOut_BeginFinalEncounter("first boss 6745 defeated")
                    If Agent_GetAgentInfo($target, "PlayerNumber") = 6741 Then
                        $g_b_FinalBossDefeated = True
                        $g_b_KilroyLeash = False
                    EndIf
                    Out("Foe defeated: " & $target & " (confirmed kills: " & $g_i_PunchConfirmedKills & ")")
                Else
                    Out("Live target became invalid: " & $target)
                    Return False
                EndIf
                $iPreviousTarget = $target
            EndIf
            $target = Brawling_GetNextFoe($iPreviousTarget, $x)
            If $target = 0 Then Return True
            $bEngaged = False
        EndIf
        ; Do not stay locked on a boss while ordinary foes are alive nearby.
        ; Retarget only between casts, and retain regular foe locks until death.
        If Not Brawling_IsCasting() And ($hPriorityScan = 0 Or TimerDiff($hPriorityScan) >= 250) Then
            $hPriorityScan = TimerInit()
            Local $iUpgrade = Brawling_GetPriorityUpgrade($target, $x)
            If $iUpgrade > 0 Then
                Out("Combat priority switch: " & Agent_GetAgentInfo($target, "PlayerNumber") & " -> " & Agent_GetAgentInfo($iUpgrade, "PlayerNumber"))
                $iPreviousTarget = $target
                $target = $iUpgrade
                $bEngaged = False
            EndIf
        EndIf
        Local $fFoeHP = Agent_GetAgentInfo($target, "HP")
        If $target <> $iProgressTarget Or $fFoeHP < $fLastFoeHP Then
            $hFight = TimerInit()
            $iProgressTarget = $target
            $fLastFoeHP = $fFoeHP
        EndIf
        If TimerDiff($hFight) >= 180000 Then ExitLoop
        Local $iKilroy = PunchOut_GetKilroy()
        If $g_b_KilroyLeash And $iKilroy = 0 And Brawling_GetDistance($target, -2) > $PUNCH_UNTRACKED_DEFENSE_RANGE Then
            Map_MoveLayer(Agent_GetAgentInfo(-2, "X"), Agent_GetAgentInfo(-2, "Y"), Agent_GetAgentInfo(-2, "Plane"))
            Out("Kilroy not tracked; deferring distant foe: " & $target)
            Return True ; Rescan for nearby attackers; route movement remains held.
        EndIf
        If $iKilroy > 0 And Not PunchOut_WithinKilroy($target, $iKilroy) Then
            Map_MoveLayer(Agent_GetAgentInfo(-2, "X"), Agent_GetAgentInfo(-2, "Y"), Agent_GetAgentInfo(-2, "Plane"))
            Out("Foe moved outside Kilroy leash; deferring pursuit: " & $target)
            Return True ; ClearArea will rescan; no kill counted.
        EndIf
        If $iKilroy > 0 And Brawling_GetDistance(-2, $iKilroy) > $PUNCH_KILROY_RANGE Then
            If Not Brawling_IsCasting() Then Map_MoveLayer(Agent_GetAgentInfo($iKilroy, "X"), Agent_GetAgentInfo($iKilroy, "Y"), Agent_GetAgentInfo(-2, "Plane"))
            $bEngaged = False
            ContinueLoop
        EndIf
        If Not $bEngaged Then
            If PunchOut_EnergyFailsafe() Then Return False
            If PunchOut_IsPunched() Then ContinueLoop
            Agent_ChangeTarget($target)
            Agent_Attack($target)
            $hAttack = TimerInit()
            $hDiagnostic = TimerInit()
            $iNextSlot = 1
            $bEngaged = True
            Out("Engaging foe ID " & $target & " model=" & Agent_GetAgentInfo($target, "PlayerNumber") & " priority=" & Brawling_GetModelPriority(Agent_GetAgentInfo($target, "PlayerNumber")) & " (distance " & Round(Brawling_GetDistance($target, -2)) & ")")
            If Not PunchOut_SafetyWait(250, $target) Then Return False
            ContinueLoop
        EndIf
        ; Check for obstruction only while approaching, never during a cast or melee.
        Local $fCombatDistance = Brawling_GetDistance(-2, $target)
        Local $fCombatX = Agent_GetAgentInfo(-2, "X"), $fCombatY = Agent_GetAgentInfo(-2, "Y")
        If $iStuckTarget <> $target Then
            $iStuckTarget = $target
            $iCombatStuckAttempts = 0
            $fBestCombatDistance = $fCombatDistance
            $fCombatWatchX = $fCombatX
            $fCombatWatchY = $fCombatY
            $hCombatStuck = TimerInit()
        ElseIf $fCombatDistance < $fBestCombatDistance - 200 Then
            $fBestCombatDistance = $fCombatDistance
            $iCombatStuckAttempts = 0
        EndIf
        If $fCombatDistance <= 200 Or Brawling_IsCasting() Or Brawling_ComputeDistance($fCombatWatchX, $fCombatWatchY, $fCombatX, $fCombatY) >= $PUNCH_STUCK_MIN_MOVE Then
            $fCombatWatchX = $fCombatX
            $fCombatWatchY = $fCombatY
            $hCombatStuck = TimerInit()
        ElseIf TimerDiff($hCombatStuck) >= $PUNCH_STUCK_MS And $iCombatStuckAttempts < $PUNCH_STUCK_MAX_ATTEMPTS Then
            $iCombatStuckAttempts += 1
            PunchOut_TryUnstuck(Agent_GetAgentInfo($target, "X"), Agent_GetAgentInfo($target, "Y"), $iCombatStuckAttempts, 0, $target)
            $fCombatWatchX = Agent_GetAgentInfo(-2, "X")
            $fCombatWatchY = Agent_GetAgentInfo(-2, "Y")
            $hCombatStuck = TimerInit()
            $bEngaged = False
            ContinueLoop ; Recovery, priority switching and re-engagement happen first.
        EndIf
        If Brawling_IsCasting() Then ContinueLoop

        ; No hard 150-unit gate: let the game approach into skill range.
        ; Rotate even when a ready skill fails, rather than starving other slots.
        Local $iLastSlot = Party_GetPartyContextInfo("IsHardMode") ? 7 : 6
        Local $bAttempted = False, $bUsed = False
        For $iOffset = 0 To $iLastSlot - 1
            Local $iSlot = PunchOut_WrapIndex($iNextSlot, $iOffset, $iLastSlot)
            If PunchOut_IsRecoverySlot($iSlot) Then ContinueLoop
            If Not Brawling_SkillReady($iSlot) Then ContinueLoop
            $bAttempted = True
            $iNextSlot = PunchOut_WrapIndex($iSlot + 1, 0, $iLastSlot)
            $bUsed = Brawling_UseSkillEx($iSlot, $target)
            If $bUsed Then
                Local $hAfterSkill = TimerInit()
                While $BotRunning And TimerDiff($hAfterSkill) < 450
                    If PunchOut_EnergyFailsafe() Then Return False
                    If PunchOut_IsPunched() Then ExitLoop
                    Sleep(20)
                WEnd
            ElseIf TimerDiff($hDiagnostic) >= 3000 Then
                Out("Foe " & $target & ": skill " & $iSlot & " not confirmed; trying next slot. Distance " & Round(Brawling_GetDistance($target, -2)))
                $hDiagnostic = TimerInit()
            EndIf
            ExitLoop
        Next
        If Not $bAttempted And TimerDiff($hDiagnostic) >= 3000 Then
            Out("Foe " & $target & ": no ready combat skills; continuing basic attack.")
            $hDiagnostic = TimerInit()
        EndIf
        If PunchOut_EnergyFailsafe() Then Return False
        If Not $bUsed And TimerDiff($hAttack) > 1500 Then
            If Brawling_IsValidFoe($target, 0) And Not PunchOut_IsPunched() And Not Brawling_IsCasting() Then
                Agent_ChangeTarget($target)
                Agent_Attack($target)
                $hAttack = TimerInit()
            EndIf
        EndIf
    WEnd
    If $BotRunning And Map_GetCharacterInfo("MapID") = $MAP_ID_FRONIS Then Update("Combat timeout: foe " & $target & " not cleared.")
    Return False
EndFunc

Func Brawling_ClearArea($range = 1500)
    While $BotRunning And Not $g_b_PunchAbortRun
        If PunchOut_EnergyFailsafe() Then Return False
        If PunchOut_IsPunched() Then
            If Not PunchOut_RecoverFromPunch() Then Return False
        EndIf
        If PunchOut_EnergyFailsafe() Then Return False
        If PunchOut_IsPunched() Then ContinueLoop
        If Map_GetCharacterInfo("MapID") <> $MAP_ID_FRONIS Then Return False
        Local $target = Brawling_GetNextFoe(0, $range)
        If $target = 0 Then Return True
        ; Pass the exact selected target to combat, rather than selecting twice.
        If Not Brawling_Fight($range, $target) Then Return False
    WEnd
    Return False
EndFunc

Func Brawling_MoveTo($aDestX, $aDestY, $aAggroRange = 1500)
    Return PunchOut_MoveToWait($aDestX, $aDestY, 150, 60000, 0, $aAggroRange)
EndFunc
#EndRegion Combat

#Region Loot
Func PickUpLoot($a_f_MaxDistance = 600)
    Local $lAgentArray = Item_GetItemArray()
    Local $maxitems = $lAgentArray[0]

    For $i = 1 To $maxitems
        Local $aItemPtr = $lAgentArray[$i]
        Local $aItemAgentID = Item_GetItemInfoByPtr($aItemPtr, "AgentID")

        If PunchOut_EnergyFailsafe() Then Return
        If GetIsDead(-2) Then Return
        If $aItemAgentID = 0 Then ContinueLoop ; If Item is not on the ground
        If Map_GetCharacterInfo("MapID") = $MAP_ID_FRONIS Then
            If Not $BotRunning Or PunchOut_IsPunched() Then Return
            If Brawling_GetNextFoe(0, $PUNCH_COMBAT_RANGE) > 0 Then Return
            If Brawling_GetDistance($aItemAgentID, -2) > $a_f_MaxDistance Then ContinueLoop
            Local $iKilroy = PunchOut_GetKilroy()
            If $g_b_KilroyLeash And $iKilroy = 0 Then Return
            If Not PunchOut_WithinKilroy($aItemAgentID, $iKilroy) Then ContinueLoop
        EndIf

        If CanPickUp($aItemPtr) Then
            Item_PickUpItem($aItemAgentID)
            Local $lDeadlock = TimerInit()
            While GetItemAgentExists($aItemAgentID)
                If PunchOut_EnergyFailsafe() Then Return
                Sleep(30)
                If PunchOut_EnergyFailsafe() Then Return
                If GetIsDead(-2) Then Return
                If Map_GetCharacterInfo("MapID") = $MAP_ID_FRONIS Then
                    If Not $BotRunning Or PunchOut_IsPunched() Or Brawling_GetNextFoe(0, $PUNCH_COMBAT_RANGE) > 0 Then Return
                    $iKilroy = PunchOut_GetKilroy()
                    If $g_b_KilroyLeash And $iKilroy = 0 Then Return
                    If Not PunchOut_WithinKilroy(-2, $iKilroy) Or Not PunchOut_WithinKilroy($aItemAgentID, $iKilroy) Then
                        Map_MoveLayer(Agent_GetAgentInfo(-2, "X"), Agent_GetAgentInfo(-2, "Y"), Agent_GetAgentInfo(-2, "Plane"))
                        Return
                    EndIf
                EndIf
                If TimerDiff($lDeadlock) > 10000 Then ExitLoop
            WEnd
        EndIf
    Next
EndFunc   ;==>PickUpLoot

;~ Description: Test if an Item agent exists.
Func GetItemAgentExists($aItemAgentID)
    Return (Agent_GetAgentPtr($aItemAgentID) > 0 And $aItemAgentID < Item_GetMaxItems())
EndFunc   ;==>GetItemAgentExists

Func PunchOut_IsProtectedLoot($a_i_ModelID, $a_i_ExtraID = 0)
    If $a_i_ModelID = $ITEM_ID_Lockpicks Then Return True
    If $a_i_ModelID <> $ITEM_ID_Dyes Then Return False
    Return $a_i_ExtraID = $ITEM_ExtraID_BlackDye Or $a_i_ExtraID = $ITEM_ExtraID_WhiteDye
EndFunc

Func CanPickUp($aItemPtr)
    Local $lModelID = Item_GetItemInfoByPtr($aItemPtr, "ModelID")
    Local $aExtraID = Item_GetItemInfoByPtr($aItemPtr, "ExtraID")
    Local $lRarity = Item_GetItemInfoByPtr($aItemPtr, "Rarity")

    If PunchOut_IsProtectedLoot($lModelID, $aExtraID) Then
        Return True ; Lockpicks, black dye, white dye (regardless of rarity)
    ElseIf (($lModelID == 2511) And (Item_GetInventoryInfo("GoldCharacter") < 99000)) Then
        Return True ; gold coins (only pick if character has less than 99k in inventory)
    ElseIf ($lModelID == $ITEM_ID_Dyes) Then
        Return False ; other dye colors
    Elseif ($RARITY_White == $lRarity) Then ; white items
        Return True
    Elseif ($RARITY_Blue == $lRarity) Then ;blue items
        Return True
    ElseIf ($lRarity == $RARITY_Gold) Then ; gold items
        Return True
    ElseIf ($lRarity == $RARITY_Purple) Then ; purple items
        Return True
    ElseIf ($lModelID == 27044) Then
        Return True ; Stone Summit Emblem
    ElseIf $lModelID == 5585 Then ; Dwarven Ale
        Return True
    ElseIf ($lModelID == 24593) Then ; Aged Dwarven Ale
        Return True ; Aged Dwarven Ale
    ElseIf PunchOut_IsFestivalItem($lModelID) Then
        Return True
    ElseIf IsPcon($aItemPtr) Then ; regular cons, not festival drops
        Return False
    ElseIf IsRareMaterial($aItemPtr) Then ; rare Mats
        Return True
    Else
        Return False
    EndIf
EndFunc   ;==>CanPickUp

Func PunchOut_IsFestivalItem($a_i_ModelID)
    Switch $a_i_ModelID
        Case 910, 2513, 5585, 6049, 6366, 6367, 6375, 15477, 19171, 19172, 19173, 22190, 24593, 28435, 30855, 31145, 31146, 35124, 36682
            Return True ; Alcohol
        Case 6376, 21809, 21810, 21813, 36683
            Return True ; Party
        Case 18345, 21492, 21812, 22269, 22644, 22752, 28436, 36681
            Return True ; Sweets
        Case 6370, 21488, 21489, 22191, 26784, 28433, 28434
            Return True ; DP Removal
        Case 15837, 21490, 30648, 31020
            Return True ; Tonic
    EndSwitch
    Return False
EndFunc

Func IsPcon($aItemPtr)
    Local $lModelID = Item_GetItemInfoByPtr($aItemPtr, "ModelID")
    For $i = 1 To $GC_AI_PCONS[0]
        If $GC_AI_PCONS[$i] = $lModelID Then Return True
    Next
    Return False
EndFunc

Func IsRareMaterial($aItemPtr)
    Return Item_GetItemIsRareMaterial($aItemPtr)
EndFunc

Func IsCraftingMaterial($aModelID)
    For $i = 1 To $GC_AI_ALL_MATERIALS[0]
        If $GC_AI_ALL_MATERIALS[$i] = $aModelID Then Return True
    Next
    Return False
EndFunc
#EndRegion Loot
