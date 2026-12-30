namespace Diggy

abbrev RunId := Nat
abbrev JobId := Nat

inductive JobStatus where
  | pending | cancelled | completed | rebuilt
  deriving DecidableEq, Repr

structure DelayedJob where
  runId : RunId
  id : JobId
  dueTick : Nat
  status : JobStatus
  deriving DecidableEq, Repr

structure JobsState where
  mapId : Nat
  currentRun : RunId
  initializedRuns : List RunId
  nextJobId : JobId
  jobs : List DelayedJob
  deriving DecidableEq, Repr

namespace JobsState

/-- Initializing an already seen run is a no-op, including on the same map. -/
def initializeRun (state : JobsState) (runId : RunId) : JobsState :=
  if runId ∈ state.initializedRuns then state
  else
    { state with
      currentRun := runId
      initializedRuns := runId :: state.initializedRuns }

/-- A delayed job may only be submitted for the initialized current run. -/
def submit (state : JobsState) (runId : RunId) (dueTick : Nat) : JobsState :=
  if runId = state.currentRun ∧ runId ∈ state.initializedRuns then
    let job : DelayedJob :=
      { runId := runId, id := state.nextJobId, dueTick := dueTick, status := .pending }
    { state with nextJobId := state.nextJobId + 1, jobs := job :: state.jobs }
  else state

/-- Generic status transition guarded by both the current run and the job's own run. -/
def transition (state : JobsState) (runId : RunId) (jobId : JobId)
    (status : JobStatus) : JobsState :=
  if runId = state.currentRun then
    { state with jobs := state.jobs.map (fun job =>
      if job.runId = runId ∧ job.id = jobId then { job with status := status } else job) }
  else state

def cancel (state : JobsState) (runId : RunId) (jobId : JobId) : JobsState :=
  state.transition runId jobId .cancelled

def complete (state : JobsState) (runId : RunId) (jobId : JobId) : JobsState :=
  state.transition runId jobId .completed

def rebuild (state : JobsState) (runId : RunId) (jobId : JobId) : JobsState :=
  state.transition runId jobId .rebuilt

end JobsState

theorem initializeRun_idempotent (state : JobsState) (runId : RunId) :
    (state.initializeRun runId).initializeRun runId = state.initializeRun runId := by
  simp only [JobsState.initializeRun]
  split <;> simp_all

theorem initializeRun_new_sets_current (state : JobsState) (runId : RunId)
    (hnew : runId ∉ state.initializedRuns) :
    (state.initializeRun runId).currentRun = runId := by
  simp [JobsState.initializeRun, hnew]

theorem initializeRun_preserves_map (state : JobsState) (runId : RunId) :
    (state.initializeRun runId).mapId = state.mapId := by
  simp only [JobsState.initializeRun]
  split <;> rfl

theorem old_run_cannot_submit (state : JobsState) (runId : RunId) (dueTick : Nat)
    (hold : runId ≠ state.currentRun) : state.submit runId dueTick = state := by
  simp [JobsState.submit, hold]

theorem old_run_cannot_cancel (state : JobsState) (runId : RunId) (jobId : JobId)
    (hold : runId ≠ state.currentRun) : state.cancel runId jobId = state := by
  simp [JobsState.cancel, JobsState.transition, hold]

theorem old_run_cannot_complete (state : JobsState) (runId : RunId) (jobId : JobId)
    (hold : runId ≠ state.currentRun) : state.complete runId jobId = state := by
  simp [JobsState.complete, JobsState.transition, hold]

theorem old_run_cannot_rebuild (state : JobsState) (runId : RunId) (jobId : JobId)
    (hold : runId ≠ state.currentRun) : state.rebuild runId jobId = state := by
  simp [JobsState.rebuild, JobsState.transition, hold]

/-- Same-map restart still isolates all old delayed work by `runId`. -/
theorem same_map_restart_isolates_old_jobs (state : JobsState) (oldRun newRun : RunId)
    (dueTick : Nat) (hnew : newRun ∉ state.initializedRuns)
    (hchange : oldRun ≠ newRun) :
    let restarted := state.initializeRun newRun
    restarted.mapId = state.mapId ∧
      restarted.submit oldRun dueTick = restarted := by
  let restarted := state.initializeRun newRun
  have hcurrent : restarted.currentRun = newRun := by
    exact initializeRun_new_sets_current state newRun hnew
  have hold : oldRun ≠ restarted.currentRun := by
    simp only [hcurrent]
    exact hchange
  exact ⟨initializeRun_preserves_map state newRun, old_run_cannot_submit restarted oldRun dueTick hold⟩

end Diggy
