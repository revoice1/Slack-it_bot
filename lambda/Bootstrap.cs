using Amazon.Lambda.PowerShellHost;

namespace basic
{
    public class Bootstrap : PowerShellFunctionHost
    {
        public Bootstrap() : base("slack-it_bot.ps1")
        {
        }
    }
}
