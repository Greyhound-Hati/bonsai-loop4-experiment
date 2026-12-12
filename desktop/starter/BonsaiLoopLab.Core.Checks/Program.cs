using BonsaiLoopLab.Core;
static void Check(bool value,string label){if(!value)throw new Exception("FAIL: "+label);Console.WriteLine("PASS: "+label);}
static void Throws<T>(Action action,string label) where T:Exception{try{action();}catch(T){Console.WriteLine("PASS: "+label);return;}throw new Exception("Expected "+typeof(T).Name+": "+label);}
var idle=new WorkerView(WorkerState.Idle,true,true,null,null,null,false);
var approved=new PlanApproval("abc","abc",true,false,true);
Check(CommandPolicy.CanExecute(Verb.Start,idle,approved).Allowed,"approved exact plan");
Check(!CommandPolicy.CanExecute(Verb.Start,idle,approved with {ReceiptHash="different"}).Allowed,"changed plan");
Check(!CommandPolicy.CanExecute(Verb.Start,idle with {Fresh=false},approved).Allowed,"stale state");
var running=idle with {State=WorkerState.Running,CampaignId="run",Generation="worker",Version=4};
Check(CommandPolicy.CanExecute(Verb.Pause,running).Allowed,"pause running");
Check(!CommandPolicy.CanExecute(Verb.Resume,running).Allowed,"no resume while running");
Check(!CommandPolicy.CanExecute(Verb.Stop,running with {PendingCommand=true}).Allowed,"pending acknowledgement");
Check(CommandPolicy.CanExecute(Verb.Resume,running with {State=WorkerState.Paused}).Allowed,"resume paused");
Check(!CommandPolicy.CanExecute(Verb.Stop,running with {Generation=null}).Allowed,"missing worker identity");
Check(WorkloadMath.Calculate(13,32,2,25,30).Attempts==832,"workload");
Check(WorkloadMath.Calculate(13,32,2,null,30).EstimatedSeconds is null,"unknown estimate");
Throws<OverflowException>(()=>WorkloadMath.Calculate(long.MaxValue,2,2,1,1),"checked arithmetic");
var keys=Enumerable.Range(0,4).Select(i=>new CaseKey("fixture","case"+i,"screen","v1",42,0,"conditions")).ToArray();
Attempt A(int n,bool correct,double? decode=40)=>new(keys[n],Outcome.Scored,correct,decode,3);
var baseRows=new[]{A(0,true),A(1,false),A(2,true),A(3,false)};
var candidate=new[]{A(0,false),A(1,true),A(2,true,null),new Attempt(keys[3],Outcome.TechnicalFailure,null,null,null)};
var result=EvidenceComparison.Compare(keys,candidate,baseRows);
Check(result.Matched==3&&result.Wins==1&&result.Losses==1&&result.Ties==1&&result.DeltaPercentagePoints==0,"paired delta, not independent denominators");
Check(result.Candidate.TechnicalFailures==1&&result.Candidate.Scored==3&&result.Decode.Count==2,"coverage and missing metric");
Check(EvidenceComparison.Compare(keys,Array.Empty<Attempt>(),baseRows).DeltaPercentagePoints is null,"no matches");
Throws<ArgumentException>(()=>EvidenceComparison.Compare(keys,candidate.Append(candidate[0]),baseRows),"duplicate key");
var points=new[]{new FrontierPoint("reference","cohort",4,4,4,75,43),new FrontierPoint("better","cohort",4,4,4,81,40),new FrontierPoint("dominated","cohort",4,4,4,78,38),new FrontierPoint("incomplete","cohort",4,3,3,100,100)};
Check(Pareto.Efficient(points).SetEquals(new[]{"reference","better"}),"Pareto excludes dominated and incomplete");
Throws<ArgumentException>(()=>Pareto.Efficient(points.Append(points[0] with {ConfigurationId="other",CohortId="other"})),"incomparable cohort");
