using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading;

class RunTest
{
    static int Main(string[] args)
    {
        bool p2=args.Length==1 && args[0]=="--p2";
        string root=AppDomain.CurrentDomain.BaseDirectory;
        string dir=Path.Combine(root,"runs",DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N").Substring(0,6));
        Directory.CreateDirectory(dir);
        Console.WriteLine("Paired logs: "+dir);
        var children=new List<Process>();
        var writers=new List<StreamWriter>();
        var gate=new object();
        bool cancelled=false;
        Console.CancelKeyPress+=(s,e)=>{e.Cancel=true;Volatile.Write(ref cancelled,true);};
        try{
            foreach(string role in new[]{"server","client"}){
                var writer=File.CreateText(Path.Combine(dir,role+".log"));writers.Add(writer);writer.AutoFlush=true;
                var child=new Process();
                string bin=Path.Combine(root,"client");
                child.StartInfo=new ProcessStartInfo(Path.Combine(bin,"AnonymousProbe.exe"),role+" \""+dir+"\""+(p2?" "+Process.GetCurrentProcess().Id:"")){
                    WorkingDirectory=bin,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
                DataReceivedEventHandler line=(sender,e)=>{if(e.Data!=null)lock(gate){writer.WriteLine(e.Data);Console.WriteLine("["+role+"] "+e.Data);}};
                child.OutputDataReceived+=line;child.ErrorDataReceived+=line;
                child.Start();children.Add(child);child.BeginOutputReadLine();child.BeginErrorReadLine();
            }
            bool running;
            do{
                running=false;
                foreach(var p in children){
                    if(!p.HasExited)running=true;
                    else if(p.ExitCode!=0)throw new Exception("Probe exited with code "+p.ExitCode+".");
                }
                if(Volatile.Read(ref cancelled))throw new Exception("Test cancelled.");
                if(running)Thread.Sleep(200);
            }while(running);
            foreach(var p in children)p.WaitForExit();
            Console.WriteLine("PASS on both sides.");return 0;
        }catch(Exception ex){Console.Error.WriteLine(ex.Message);return 1;}
        finally{foreach(var p in children){if(!p.HasExited)p.Kill();p.WaitForExit();p.Dispose();}foreach(var w in writers)w.Dispose();}
    }
}
