namespace Diggy

structure ScienceOutputs where
  automation : Nat
  logistic : Nat
  chemical : Nat
  metallurgic : Nat
  electromagnetic : Nat
  agricultural : Nat
  cryogenic : Nat
  deriving DecidableEq, Repr

def scienceTarget : Nat := 2000

abbrev TargetsMet (outputs : ScienceOutputs) : Prop :=
  outputs.automation ≥ scienceTarget ∧
  outputs.logistic ≥ scienceTarget ∧
  outputs.chemical ≥ scienceTarget ∧
  outputs.metallurgic ≥ scienceTarget ∧
  outputs.electromagnetic ≥ scienceTarget ∧
  outputs.agricultural ≥ scienceTarget ∧
  outputs.cryogenic ≥ scienceTarget

/-- `muted = true` suppresses the milestone even when all seven outputs are ready. -/
abbrev VictoryReady (outputs : ScienceOutputs) (muted : Bool) : Prop :=
  TargetsMet outputs ∧ muted = false

structure VictoryState where
  completed : Bool
  achieveCount : Nat
  deriving DecidableEq, Repr

/-- The only transition which calls `achieve`. -/
def checkVictory (outputs : ScienceOutputs) (muted : Bool) (state : VictoryState) :
    VictoryState :=
  if VictoryReady outputs muted ∧ state.completed = false then
    { completed := true, achieveCount := state.achieveCount + 1 }
  else state

theorem victory_ready_iff_all_seven (outputs : ScienceOutputs) (muted : Bool) :
    VictoryReady outputs muted ↔
      (outputs.automation ≥ 2000 ∧ outputs.logistic ≥ 2000 ∧
       outputs.chemical ≥ 2000 ∧ outputs.metallurgic ≥ 2000 ∧
       outputs.electromagnetic ≥ 2000 ∧ outputs.agricultural ≥ 2000 ∧
       outputs.cryogenic ≥ 2000) ∧ muted = false := by
  rfl

theorem victory_requires_automation {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.automation ≥ 2000 := h.1.1
theorem victory_requires_logistic {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.logistic ≥ 2000 := h.1.2.1
theorem victory_requires_chemical {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.chemical ≥ 2000 := h.1.2.2.1
theorem victory_requires_metallurgic {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.metallurgic ≥ 2000 := h.1.2.2.2.1
theorem victory_requires_electromagnetic {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.electromagnetic ≥ 2000 := h.1.2.2.2.2.1
theorem victory_requires_agricultural {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.agricultural ≥ 2000 := h.1.2.2.2.2.2.1
theorem victory_requires_cryogenic {outputs : ScienceOutputs} {muted : Bool}
    (h : VictoryReady outputs muted) : outputs.cryogenic ≥ 2000 := h.1.2.2.2.2.2.2

theorem victory_not_ready_cannot_achieve (outputs : ScienceOutputs) (muted : Bool)
    (state : VictoryState) (hnot : ¬VictoryReady outputs muted) :
    checkVictory outputs muted state = state := by
  rw [checkVictory, ite_eq_right]
  intro h
  exact hnot h.1

theorem victory_already_completed_cannot_achieve_again (outputs : ScienceOutputs)
    (muted : Bool) (state : VictoryState) (hcompleted : state.completed = true) :
    checkVictory outputs muted state = state := by
  rw [checkVictory, ite_eq_right]
  intro h
  simp [hcompleted] at h

theorem victory_check_idempotent (outputs : ScienceOutputs) (muted : Bool)
    (state : VictoryState) :
    checkVictory outputs muted (checkVictory outputs muted state) =
      checkVictory outputs muted state := by
  by_cases hready : VictoryReady outputs muted ∧ state.completed = false
  · have hresult : checkVictory outputs muted state =
        { completed := true, achieveCount := state.achieveCount + 1 } := by
      rw [checkVictory, ite_eq_left hready]
    rw [hresult, checkVictory, ite_eq_right]
    simp
  · have hresult : checkVictory outputs muted state = state := by
      rw [checkVictory, ite_eq_right hready]
    rw [hresult, hresult]

/-- A successful check adds exactly one achievement and latches completion. -/
theorem victory_success_adds_one (outputs : ScienceOutputs) (muted : Bool)
    (state : VictoryState) (hready : VictoryReady outputs muted)
    (hnotcompleted : state.completed = false) :
    (checkVictory outputs muted state).achieveCount = state.achieveCount + 1 ∧
      (checkVictory outputs muted state).completed = true := by
  have hcond : VictoryReady outputs muted ∧ state.completed = false :=
    ⟨hready, hnotcompleted⟩
  rw [checkVictory, ite_eq_left hcond]
  exact ⟨rfl, rfl⟩

end Diggy
