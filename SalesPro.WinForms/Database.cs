using Microsoft.Data.SqlClient;
using System.Data;
using System.Globalization;
namespace SalesPro.WinForms;
public sealed class Database(string connectionString)
{
    public async Task<List<Dictionary<string,object?>>> Query(string sql, Dictionary<string,object?>? args=null, bool procedure=false)
    {
        await using var connection=new SqlConnection(connectionString);
        await connection.OpenAsync();
        await using var command=new SqlCommand(sql,connection);
        if(procedure) command.CommandType=CommandType.StoredProcedure;
        foreach(var p in args ?? new()) command.Parameters.AddWithValue("@"+p.Key,p.Value??DBNull.Value);
        await using var reader=await command.ExecuteReaderAsync();
        var rows=new List<Dictionary<string,object?>>();
        while(await reader.ReadAsync()) { var row=new Dictionary<string,object?>(); for(int i=0;i<reader.FieldCount;i++) row[reader.GetName(i)]=reader.IsDBNull(i)?null:reader.GetValue(i); rows.Add(row); }
        return rows;
    }
    public async Task<bool> Allowed(int userId,string permission) => Convert.ToBoolean((await Query("SELECT dbo.fn_HasPermission(@id,@permission) AS Allowed",new(){{"id",userId},{"permission",permission}}))[0]["Allowed"]);
    public static string Display(object? value) => value switch { null=>"—", DateTime d=>d.ToString("dd MMM yyyy HH:mm",CultureInfo.InvariantCulture),decimal n=>n.ToString("N2",CultureInfo.InvariantCulture),bool b=>b?"Yes":"No",string s=>s switch {"Thường"=>"Regular","Thân thiết"=>"Loyal","Nam"=>"Male","Nữ"=>"Female","Khác"=>"Other",_=>s},_=>Convert.ToString(value,CultureInfo.InvariantCulture)??""};
    public static string Money(object? value)=>Convert.ToDecimal(value??0).ToString("N0",CultureInfo.InvariantCulture)+" ₫";
}
