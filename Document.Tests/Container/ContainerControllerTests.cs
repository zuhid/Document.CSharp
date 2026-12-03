using Azure.Storage.Blobs;
using Microsoft.AspNetCore.Mvc.Testing;
using System.Net.Http.Json;
using Zuhid.Document;
using Zuhid.Document.Models;

namespace Document.Tests.Container;

/// <summary>
/// Calls the real /container API over HTTP against Azurite.
/// Start Azurite first (see docker_install_azurite in scripts.sh).
/// </summary>
public class ContainerControllerTests(WebApplicationFactory<Program> factory) : IClassFixture<WebApplicationFactory<Program>>, IAsyncLifetime
{
    private readonly HttpClient httpClient = factory.CreateClient();
    private readonly BlobServiceClient blobServiceClient = new("UseDevelopmentStorage=true");
    private readonly List<string> createdNames = [];

    private string NewContainerName()
    {
        var name = $"it-{Guid.NewGuid():N}";
        createdNames.Add(name);
        return name;
    }

    private Task<HttpResponseMessage> SendDeleteAsync(string name)
    {
        return httpClient.SendAsync(new HttpRequestMessage(HttpMethod.Delete, "/container")
        {
            Content = JsonContent.Create(new ContainerModel(name)),
        });
    }

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var name in createdNames)
        {
            await blobServiceClient.GetBlobContainerClient(name).DeleteIfExistsAsync();
        }
    }

    [Fact]
    public async Task Get_ReturnsExistingContainers()
    {
        // Arrange
        var name = NewContainerName();
        await blobServiceClient.GetBlobContainerClient(name).CreateAsync();
        // Act
        var response = await httpClient.GetAsync("/container");
        // Assert
        response.EnsureSuccessStatusCode();
        var result = await response.Content.ReadFromJsonAsync<List<string>>();
        Assert.Contains(name, result!);
    }

    [Fact]
    public async Task Add_CreatesContainer()
    {
        // Arrange
        var name = NewContainerName();
        // Act
        var response = await httpClient.PostAsJsonAsync("/container", new ContainerModel(name));
        // Assert
        response.EnsureSuccessStatusCode();
        Assert.True(await response.Content.ReadFromJsonAsync<bool>());
        Assert.True((await blobServiceClient.GetBlobContainerClient(name).ExistsAsync()).Value);
    }

    [Fact]
    public async Task Add_ReturnsFalse_WhenContainerAlreadyExists()
    {
        // Arrange
        var name = NewContainerName();
        await blobServiceClient.GetBlobContainerClient(name).CreateAsync();
        // Act
        var response = await httpClient.PostAsJsonAsync("/container", new ContainerModel(name));
        // Assert
        response.EnsureSuccessStatusCode();
        Assert.False(await response.Content.ReadFromJsonAsync<bool>());
    }

    [Fact]
    public async Task Delete_RemovesContainer()
    {
        // Arrange
        var name = NewContainerName();
        await blobServiceClient.GetBlobContainerClient(name).CreateAsync();
        // Act
        var response = await SendDeleteAsync(name);
        // Assert
        response.EnsureSuccessStatusCode();
        Assert.True(await response.Content.ReadFromJsonAsync<bool>());
        Assert.False((await blobServiceClient.GetBlobContainerClient(name).ExistsAsync()).Value);
    }

    [Fact]
    public async Task Delete_ReturnsFalse_WhenContainerDoesNotExist()
    {
        // Arrange
        var name = NewContainerName();
        // Act
        var response = await SendDeleteAsync(name);
        // Assert
        response.EnsureSuccessStatusCode();
        Assert.False(await response.Content.ReadFromJsonAsync<bool>());
    }
}
